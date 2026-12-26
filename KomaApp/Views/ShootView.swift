import SwiftUI
import KomaCore

struct ShootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var appState: AppState

    @State private var selectedManualParam: ManualControlParameter? = nil
    @State private var isFilmStripExpanded: Bool = false
    @State private var isSettingsPopoverPresented: Bool = false
    @State private var shutterFlashOpacity: Double = 0.0
    @State private var pinchBaseZoom: CGFloat?
    @State private var isDraggingEV: Bool = false
    @State private var evHapticAccumulator: CGFloat = 0

    private var hudRotationDegrees: Double {
        appState.motionMonitor.physicalOrientation.hudRotationDegrees
    }

    var body: some View {
        let palette = appState.palette
        let engine = appState.cameraEngine

        VStack(spacing: 8) {
            topBar(palette: palette, engine: engine)
                .padding(.horizontal, 16)
                .padding(.top, 2)

            GeometryReader { geo in
                viewfinderCard(in: geo.size, palette: palette, engine: engine)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 14)

            if let param = selectedManualParam {
                manualDialDeck(for: param, palette: palette, engine: engine)
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if isFilmStripExpanded {
                quickFilmStrip(palette: palette)
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            proParameterBar(palette: palette, engine: engine)
                .padding(.horizontal, 16)

            shutterDeck(palette: palette, engine: engine)
                .padding(.horizontal, 22)
                .padding(.bottom, 70) // breathing room above floating pill tab bar
        }
        .background(palette.canvas)
        .onAppear {
            engine.requestAuthorizationAndStart()
            appState.motionMonitor.start()
        }
        .onDisappear {
            engine.stop()
            appState.motionMonitor.stop()
        }
        .onChange(of: scenePhase) { _, newPhase in
            let isActive = (newPhase == .active)
            engine.handleScenePhaseChange(isActive: isActive)
            if isActive {
                appState.motionMonitor.start()
            } else {
                appState.motionMonitor.stop()
            }
        }
        .task(id: engine.lastErrorMessage) {
            guard engine.lastErrorMessage != nil else { return }
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                engine.clearError()
            }
        }
        .sheet(isPresented: $isSettingsPopoverPresented) {
            ShootOptionsSheet(appState: appState)
                .presentationDetents([.fraction(0.72), .large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Top Bar

    private func topBar(palette: KomaPalette, engine: CameraEngine) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    KomaWordmark(palette: palette, size: 21)
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            selectedManualParam = nil
                            isFilmStripExpanded.toggle()
                        }
                    } label: {
                        KomaRecipeBadge(
                            code: appState.activeRecipe.shortCode,
                            palette: palette,
                            isActive: isFilmStripExpanded
                        )
                    }
                    .buttonStyle(.plain)
                }

                KomaStatusDotLabel(
                    text: "\(engine.activeFocalLength35mm)MM · \(engine.format.rawValue.uppercased())\(appState.motionMonitor.physicalOrientation.isLandscape ? " · LANDSCAPE" : "")",
                    palette: palette,
                    dotColor: engine.isRunning ? palette.amberAccent : palette.inkTertiary
                )
            }

            Spacer(minLength: 4)

            // Format cycler (HEIF / RAW / ProRAW)
            Button {
                cycleFormat(engine: engine)
            } label: {
                Text(engine.format.rawValue)
                    .font(KomaFont.mono(10.5, weight: .semibold))
                    .foregroundStyle(engine.format.isRaw ? palette.amberAccent : palette.inkPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(palette.surface))
                    .overlay(
                        Capsule()
                            .strokeBorder(engine.format.isRaw ? palette.amberAccent.opacity(0.6) : palette.hairline, lineWidth: 0.8)
                    )
            }
            .buttonStyle(.plain)

            // Aspect ratio cycler
            Button {
                cycleAspectRatio(engine: engine)
            } label: {
                Text(engine.aspectRatio.rawValue)
                    .font(KomaFont.mono(10.5, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(palette.surface))
                    .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.8))
            }
            .buttonStyle(.plain)

            // Signature gallery-light / darkroom shell toggle (◐)
            KomaThemeToggleButton(appearance: $appState.appearance, palette: palette)

            // Utility options button
            KomaCircleButton(
                systemName: "slider.horizontal.3",
                palette: palette,
                size: 34,
                iconSize: 13.5,
                isHighlighted: engine.isFocusPeakingEnabled || engine.isHighlightZebraEnabled || engine.timerSeconds > 0 || engine.flashMode != .off
            ) {
                isSettingsPopoverPresented = true
            }
        }
    }

    // MARK: - Viewfinder Card

    private func viewfinderCard(in availableSize: CGSize, palette: KomaPalette, engine: CameraEngine) -> some View {
        let ratio = engine.aspectRatio.portraitWidthToHeight
        let fittedSize = Self.aspectFitSize(container: availableSize, widthToHeight: ratio)

        return ZStack {
            if engine.authorizationState == .authorized {
                MetalPreviewView(
                    bridge: engine.previewBridge,
                    onTapFocus: { point in
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        engine.focusAndExpose(at: point, lock: false)
                    },
                    onLongPressLock: { point in
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        engine.focusAndExpose(at: point, lock: true)
                    },
                    onPinchZoomChanged: { scale in
                        if pinchBaseZoom == nil {
                            pinchBaseZoom = engine.currentZoomFactor
                        }
                        if let base = pinchBaseZoom {
                            engine.setZoomFactor(base * scale)
                        }
                    },
                    onPinchZoomEnded: {
                        pinchBaseZoom = nil
                    },
                    onHardwareShutter: {
                        triggerCapture(engine: engine)
                    },
                    onVerticalEVDrag: { deltaEV in
                        if !isDraggingEV {
                            isDraggingEV = true
                            evHapticAccumulator = 0
                        }
                        engine.adjustEVBias(by: Float(deltaEV))
                        evHapticAccumulator += deltaEV
                        if abs(evHapticAccumulator) >= 0.3 {
                            UISelectionFeedbackGenerator().selectionChanged()
                            evHapticAccumulator = 0
                        }
                    },
                    onVerticalEVDragEnded: {
                        withAnimation(.easeOut(duration: 0.2)) {
                            isDraggingEV = false
                        }
                        evHapticAccumulator = 0
                    },
                    isHardwareShutterEnabled: appState.selectedTab == .shoot && !isSettingsPopoverPresented
                )
            } else {
                CameraStandbyView(
                    state: engine.authorizationState,
                    palette: palette,
                    onRequestPermission: {
                        engine.requestAuthorizationAndStart()
                    }
                )
            }

            if appState.showGrid && engine.authorizationState == .authorized {
                RuleOfThirdsGridOverlay()
            }

            if appState.showLevel && engine.authorizationState == .authorized {
                HorizonLevelOverlay(
                    rollAngleDegrees: appState.motionMonitor.rollAngleDegrees,
                    isLevel: appState.motionMonitor.isLevel
                )
            }

            if let focusPoint = engine.focusReticlePoint {
                FocusReticleOverlay(
                    normalizedPoint: focusPoint,
                    isLocked: engine.isAEAFLocked,
                    evBias: engine.liveEVBias,
                    minEV: engine.minEVBias,
                    maxEV: engine.maxEVBias,
                    isDraggingEV: isDraggingEV,
                    hudRotationDegrees: hudRotationDegrees
                )
            } else if isDraggingEV {
                FloatingEVDragPill(
                    evBias: engine.liveEVBias,
                    hudRotationDegrees: hudRotationDegrees
                )
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }

            // Top & Bottom HUD overlays inside viewfinder
            VStack(spacing: 8) {
                HStack(alignment: .top) {
                    if appState.showHistogram && engine.authorizationState == .authorized {
                        HistogramView(data: engine.histogram)
                    }
                    Spacer()

                    HStack(spacing: 6) {
                        if engine.isAEAFLocked {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                engine.unlockAEAF()
                            } label: {
                                Text("UNLOCK")
                                    .font(KomaFont.mono(9.5, weight: .bold))
                                    .foregroundStyle(Color.black)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(Color(hex: "#DFA93C")))
                            }
                            .buttonStyle(.plain)
                        }

                        if engine.isFocusPeakingActive {
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                engine.isFocusPeakingEnabled = false
                                if engine.isManualFocus {
                                    appState.focusPeakingInMF = false
                                }
                            } label: {
                                Text("PEAK")
                                    .font(KomaFont.mono(9.5, weight: .bold))
                                    .tracking(0.5)
                                    .foregroundStyle(Color.black)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(Color(hex: "#DFA93C")))
                            }
                            .buttonStyle(.plain)
                        }

                        if engine.isHighlightZebraEnabled {
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                appState.highlightZebraEnabled = false
                            } label: {
                                Text("ZEBRA")
                                    .font(KomaFont.mono(9.5, weight: .bold))
                                    .tracking(0.5)
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(Color(hex: "#C65A32").opacity(0.88)))
                            }
                            .buttonStyle(.plain)
                        }

                        if engine.timerSeconds > 0 {
                            Text("\(engine.timerSeconds)S")
                                .font(KomaFont.mono(10, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.black.opacity(0.54)))
                                .rotationEffect(.degrees(hudRotationDegrees))
                                .animation(.spring(response: 0.34, dampingFraction: 0.82), value: hudRotationDegrees)
                        }

                        if engine.flashMode != .off {
                            Image(systemName: engine.flashMode == .auto ? "bolt.badge.automatic.fill" : "bolt.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color(hex: "#DFA93C"))
                                .padding(6)
                                .background(Circle().fill(Color.black.opacity(0.54)))
                                .rotationEffect(.degrees(hudRotationDegrees))
                                .animation(.spring(response: 0.34, dampingFraction: 0.82), value: hudRotationDegrees)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)

                // Subtle non-intrusive error or camera interruption pill
                if let bannerMessage = engine.lastErrorMessage ?? (engine.isInterrupted ? engine.interruptionReason : nil) {
                    errorBannerPill(message: bannerMessage, dismissible: engine.lastErrorMessage != nil) {
                        withAnimation(.easeOut(duration: 0.18)) {
                            engine.clearError()
                        }
                    }
                    .padding(.horizontal, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                Spacer()

                // Bottom-inside floating focal-length selector strip
                if !engine.availableLenses.isEmpty && !engine.isUsingFrontCamera {
                    lensFocalStrip(engine: engine)
                        .padding(.bottom, 10)
                }
            }

            // Self-timer countdown overlay with cancelable pill
            if engine.countdownRemaining > 0 {
                VStack(spacing: 16) {
                    Text("\(engine.countdownRemaining)")
                        .font(KomaFont.mono(68, weight: .light))
                        .foregroundStyle(Color.white)
                        .shadow(color: .black.opacity(0.55), radius: 14)
                        .contentTransition(.numericText())
                        .rotationEffect(.degrees(hudRotationDegrees))
                        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: hudRotationDegrees)

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        engine.cancelCountdown()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("CANCEL · \(engine.countdownRemaining)S")
                                .font(KomaFont.mono(11, weight: .bold))
                                .tracking(0.8)
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.black.opacity(0.68)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("取消定时倒计时")
                }
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            }

            // Crisp shutter blink feedback
            Color.white
                .opacity(shutterFlashOpacity)
                .allowsHitTesting(false)
        }
        .frame(width: fittedSize.width, height: fittedSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 1.0)
        )
        .shadow(color: palette.shadow, radius: 14, x: 0, y: 6)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: engine.aspectRatio)
        .animation(.easeInOut(duration: 0.2), value: engine.lastErrorMessage)
    }

    private func errorBannerPill(message: String, dismissible: Bool, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(hex: "#DFA93C"))

            Text(message)
                .font(KomaFont.sans(11.5, weight: .medium))
                .foregroundStyle(Color.white)
                .lineLimit(2)

            if dismissible {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color.black.opacity(0.72)))
        .overlay(Capsule().strokeBorder(Color(hex: "#DFA93C").opacity(0.45), lineWidth: 0.8))
    }

    private func lensFocalStrip(engine: CameraEngine) -> some View {
        HStack(spacing: 4) {
            ForEach(engine.availableLenses) { lens in
                let isSelected = engine.selectedLensID == lens.id
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    engine.selectLens(lens)
                } label: {
                    Text(isSelected ? "\(lens.displayLabel)mm" : lens.displayLabel)
                        .font(KomaFont.mono(11, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? Color(hex: "#DFA93C") : Color.white.opacity(0.86))
                        .rotationEffect(.degrees(hudRotationDegrees))
                        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: hudRotationDegrees)
                        .padding(.horizontal, isSelected ? 10 : 8)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(isSelected ? Color.black.opacity(0.76) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.42))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
        )
    }

    // MARK: - Pro Manual Parameter Strip & Tactile Dial

    private func proParameterBar(palette: KomaPalette, engine: CameraEngine) -> some View {
        HStack(spacing: 6) {
            ForEach(ManualControlParameter.allCases) { param in
                let isSelected = selectedManualParam == param
                let isManual = isParameterManual(param, engine: engine)

                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        isFilmStripExpanded = false
                        selectedManualParam = (selectedManualParam == param) ? nil : param
                    }
                } label: {
                    VStack(spacing: 1.5) {
                        HStack(spacing: 2.5) {
                            Text(param.rawValue)
                                .font(KomaFont.mono(9, weight: .semibold))
                                .tracking(0.6)
                            if param == .focus && engine.isFocusPeakingActive {
                                Circle()
                                    .fill(Color(hex: "#DFA93C"))
                                    .frame(width: 4, height: 4)
                            }
                        }
                        .foregroundStyle(
                            isSelected ? palette.primaryPillText.opacity(0.8) :
                            (isManual ? palette.amberAccent : palette.inkTertiary)
                        )
                        Text(compactParameterValue(param, engine: engine))
                            .font(KomaFont.mono(10.5, weight: .semibold))
                            .foregroundStyle(
                                isSelected ? palette.primaryPillText :
                                (isManual ? palette.amberAccent : palette.inkPrimary)
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(isSelected ? palette.primaryPillFill : palette.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.clear : (isManual ? palette.amberAccent.opacity(0.55) : palette.hairline),
                                lineWidth: 0.8
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func manualDialDeck(for param: ManualControlParameter, palette: KomaPalette, engine: CameraEngine) -> some View {
        let spec = dialSpec(for: param, engine: engine)
        return VStack(spacing: 6) {
            if param == .focus {
                HStack(spacing: 8) {
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        if engine.isFocusPeakingActive {
                            engine.isFocusPeakingEnabled = false
                            if engine.isManualFocus {
                                appState.focusPeakingInMF = false
                            }
                        } else if engine.isManualFocus {
                            appState.focusPeakingInMF = true
                        } else {
                            engine.isFocusPeakingEnabled = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(engine.isFocusPeakingActive ? palette.amberAccent : palette.inkTertiary)
                                .frame(width: 6, height: 6)
                            Text(engine.isFocusPeakingActive ? "FOCUS PEAKING · ON" : "FOCUS PEAKING · OFF")
                                .font(KomaFont.mono(10, weight: .semibold))
                                .tracking(0.7)
                                .foregroundStyle(engine.isFocusPeakingActive ? palette.amberAccent : palette.inkSecondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(palette.surface))
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    engine.isFocusPeakingActive ? palette.amberAccent.opacity(0.55) : palette.hairline,
                                    lineWidth: 0.8
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
            }

            PrecisionDialView(
                title: spec.title,
                valueText: spec.valueText,
                normalizedValue: spec.normalized,
                isManualActive: spec.isManual,
                palette: palette,
                onNormalizedChange: spec.onChange,
                onResetAuto: spec.onReset
            )
        }
    }

    // MARK: - Quick Collapsible 35mm Film Strip

    private func quickFilmStrip(palette: KomaPalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(appState.recipes) { recipe in
                    let isSelected = recipe.id == appState.activeRecipeID
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        appState.selectRecipe(recipe)
                    } label: {
                        VStack(spacing: 4) {
                            FilmCanisterView(
                                recipe: recipe,
                                height: 52,
                                showFavoriteStar: false,
                                showShadow: false,
                                isSelected: isSelected
                            )
                            Text(recipe.name)
                                .font(KomaFont.mono(9.5, weight: isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? palette.amberAccent : palette.inkSecondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isSelected ? palette.sandActivePill : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.surface.opacity(0.95))
                .shadow(color: palette.shadow, radius: 10, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.hairline, lineWidth: 0.8)
        )
    }

    // MARK: - Shutter Deck

    private func shutterDeck(palette: KomaPalette, engine: CameraEngine) -> some View {
        HStack {
            // Left: Latest Roll Async Thumbnail
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                appState.selectedTab = .roll
            } label: {
                ZStack {
                    if let latest = appState.rollItems.first {
                        ThumbnailImageView(
                            url: appState.rollStore.thumbnailURL(for: latest),
                            revision: appState.thumbnailRevision(for: latest.id),
                            maxPixelSize: 200,
                            contentMode: .fill,
                            placeholderColor: palette.surfaceMuted
                        )
                    } else {
                        palette.surfaceMuted
                        Image(systemName: "photo")
                            .font(.system(size: 16))
                            .foregroundStyle(palette.inkTertiary)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 1.0)
                )
                .shadow(color: palette.shadow, radius: 8, x: 0, y: 3)
                .rotationEffect(.degrees(hudRotationDegrees))
                .animation(.spring(response: 0.34, dampingFraction: 0.82), value: hudRotationDegrees)
            }
            .buttonStyle(.plain)

            Spacer()

            // Center: Machined Tactile Shutter Button (also cancels active countdown if tapped)
            Button {
                if engine.countdownRemaining > 0 {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    engine.cancelCountdown()
                } else {
                    triggerCapture(engine: engine)
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(palette.surface)
                        .frame(width: 72, height: 72)
                        .shadow(color: palette.shadow, radius: 12, x: 0, y: 5)
                    Circle()
                        .strokeBorder(palette.inkPrimary.opacity(0.82), lineWidth: 2.2)
                        .frame(width: 72, height: 72)
                    Circle()
                        .fill(engine.isCapturing ? palette.amberAccent : palette.inkPrimary)
                        .frame(width: 56, height: 56)
                        .scaleEffect(engine.isCapturing ? 0.90 : 1.0)
                        .animation(.spring(response: 0.18, dampingFraction: 0.7), value: engine.isCapturing)
                    if engine.countdownRemaining > 0 {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(Color.black)
                    } else {
                        Circle()
                            .strokeBorder(palette.canvas.opacity(0.35), lineWidth: 1)
                            .frame(width: 48, height: 48)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(engine.authorizationState != .authorized || (engine.isCapturing && engine.countdownRemaining == 0))

            Spacer()

            // Right: Mini Active 35mm Canister (tap opens quick film strip) + Flip Camera
            HStack(spacing: 10) {
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        selectedManualParam = nil
                        isFilmStripExpanded.toggle()
                    }
                } label: {
                    FilmCanisterView(
                        recipe: appState.activeRecipe,
                        height: 44,
                        showFavoriteStar: false,
                        showShadow: false,
                        isSelected: isFilmStripExpanded
                    )
                    .frame(width: 36, height: 46)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换胶片配方")

                KomaCircleButton(
                    systemName: "arrow.triangle.2.circlepath",
                    palette: palette,
                    size: 36,
                    iconSize: 13.5
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    engine.switchCamera()
                }
                .rotationEffect(.degrees(hudRotationDegrees))
                .animation(.spring(response: 0.34, dampingFraction: 0.82), value: hudRotationDegrees)
            }
        }
    }

    // MARK: - Actions & Parameter Math

    private func triggerCapture(engine: CameraEngine) {
        guard engine.authorizationState == .authorized else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        engine.capturePhoto()

        if engine.timerSeconds == 0 {
            withAnimation(.easeIn(duration: 0.05)) {
                shutterFlashOpacity = 0.72
            }
            withAnimation(.easeOut(duration: 0.22).delay(0.06)) {
                shutterFlashOpacity = 0.0
            }
        }
    }

    private func cycleFormat(engine: CameraEngine) {
        let supported = engine.supportedFormats.isEmpty ? [CaptureFormat.heif] : engine.supportedFormats
        guard let idx = supported.firstIndex(of: engine.format) else {
            engine.setFormat(supported[0])
            return
        }
        let next = supported[(idx + 1) % supported.count]
        UISelectionFeedbackGenerator().selectionChanged()
        engine.setFormat(next)
    }

    private func cycleAspectRatio(engine: CameraEngine) {
        let all = AspectRatio.allCases
        let nextIdx = ((all.firstIndex(of: engine.aspectRatio) ?? 0) + 1) % all.count
        UISelectionFeedbackGenerator().selectionChanged()
        engine.aspectRatio = all[nextIdx]
    }

    private func isParameterManual(_ param: ManualControlParameter, engine: CameraEngine) -> Bool {
        switch param {
        case .ev: return abs(engine.liveEVBias) >= 0.05
        case .iso: return engine.isManualISO
        case .shutter: return engine.isManualShutter
        case .whiteBalance: return engine.isManualWhiteBalance
        case .focus: return engine.isManualFocus
        }
    }

    private func compactParameterValue(_ param: ManualControlParameter, engine: CameraEngine) -> String {
        switch param {
        case .ev:
            if abs(engine.liveEVBias) < 0.05 { return "0.0" }
            return String(format: "%+.1f", engine.liveEVBias)
        case .iso:
            return "\(Int(engine.liveISO.rounded()))"
        case .shutter:
            let sec = engine.liveShutterSeconds
            if sec >= 0.5 { return String(format: "%.1fs", sec) }
            return "1/\(max(1, Int((1.0 / max(sec, 0.0001)).rounded())))"
        case .whiteBalance:
            return "\(Int((engine.liveKelvin / 50).rounded() * 50))K"
        case .focus:
            return engine.isManualFocus ? String(format: "%.2f", engine.liveLensPosition) : "AF"
        }
    }

    private struct DialSpec {
        let title: String
        let valueText: String
        let normalized: Double
        let isManual: Bool
        let onChange: (Double) -> Void
        let onReset: () -> Void
    }

    private func dialSpec(for param: ManualControlParameter, engine: CameraEngine) -> DialSpec {
        switch param {
        case .ev:
            let low = Double(max(engine.minEVBias, -3.0))
            let high = Double(min(engine.maxEVBias, 3.0))
            let span = max(high - low, 0.1)
            let norm = (Double(engine.liveEVBias) - low) / span
            return DialSpec(
                title: "EXPOSURE",
                valueText: String(format: "%+.1f EV", engine.liveEVBias),
                normalized: norm,
                isManual: abs(engine.liveEVBias) >= 0.05,
                onChange: { n in
                    let val = low + n * span
                    let stepped = (val * 10).rounded() / 10
                    engine.setEVBias(Float(stepped))
                },
                onReset: { engine.setEVBias(0) }
            )

        case .iso:
            let minV = max(Double(engine.minISO), 25.0)
            let maxV = max(Double(engine.maxISO), minV + 100.0)
            let logMin = log2(minV)
            let logMax = log2(maxV)
            let norm = (log2(max(Double(engine.liveISO), minV)) - logMin) / max(logMax - logMin, 0.1)
            return DialSpec(
                title: "ISO SENSITIVITY",
                valueText: "ISO \(Int(engine.liveISO.rounded()))",
                normalized: norm,
                isManual: engine.isManualISO,
                onChange: { n in
                    let iso = pow(2.0, logMin + n * (logMax - logMin))
                    engine.setManualISO(Float(iso))
                },
                onReset: { engine.resetExposureToAuto() }
            )

        case .shutter:
            let minS = max(engine.minShutterSeconds, 1.0 / 8000.0)
            let maxS = min(max(engine.maxShutterSeconds, 0.5), 1.0)
            let logMin = log2(minS)
            let logMax = log2(maxS)
            let current = min(max(engine.liveShutterSeconds, minS), maxS)
            let norm = (log2(current) - logMin) / max(logMax - logMin, 0.1)
            return DialSpec(
                title: "SHUTTER SPEED",
                valueText: compactParameterValue(.shutter, engine: engine) + (engine.liveShutterSeconds < 0.5 ? "s" : ""),
                normalized: norm,
                isManual: engine.isManualShutter,
                onChange: { n in
                    let sec = pow(2.0, logMin + n * (logMax - logMin))
                    engine.setManualShutter(seconds: sec)
                },
                onReset: { engine.resetExposureToAuto() }
            )

        case .whiteBalance:
            let minK = 2500.0
            let maxK = 9500.0
            let norm = (Double(engine.liveKelvin) - minK) / (maxK - minK)
            return DialSpec(
                title: "WHITE BALANCE",
                valueText: "\(Int((engine.liveKelvin / 50).rounded() * 50)) K",
                normalized: norm,
                isManual: engine.isManualWhiteBalance,
                onChange: { n in
                    let k = minK + n * (maxK - minK)
                    engine.setManualKelvin(Float(k))
                },
                onReset: { engine.resetWhiteBalanceToAuto() }
            )

        case .focus:
            return DialSpec(
                title: "MANUAL FOCUS",
                valueText: engine.isManualFocus ? String(format: "%.2f", engine.liveLensPosition) : "AUTO AF",
                normalized: Double(engine.liveLensPosition),
                isManual: engine.isManualFocus,
                onChange: { n in
                    engine.setManualFocus(Float(n))
                },
                onReset: { engine.resetFocusToAuto() }
            )
        }
    }

    private static func aspectFitSize(container: CGSize, widthToHeight: Double) -> CGSize {
        guard container.width > 0 && container.height > 0 else { return .zero }
        let ratio = CGFloat(widthToHeight)
        let candidateHeight = container.width / ratio
        if candidateHeight <= container.height {
            return CGSize(width: container.width, height: candidateHeight)
        }
        return CGSize(width: container.height * ratio, height: container.height)
    }
}

/// Camera utility options sheet (Flash, Timer, Grid, Level, Histogram, Focus Peaking, Zebra, Auto-save, EXIF, Camera Control hint).
private struct ShootOptionsSheet: View {
    @Bindable var appState: AppState

    var body: some View {
        let palette = appState.palette
        let engine = appState.cameraEngine

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("拍摄设置")
                        .font(KomaFont.sans(17, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    KomaStatusDotLabel(text: "CAMERA DECK", palette: palette)
                }

                // Flash selector
                HStack {
                    Text("闪光灯")
                        .font(KomaFont.sans(14, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    HStack(spacing: 6) {
                        ForEach(FlashPreference.allCases, id: \.self) { mode in
                            let selected = engine.flashMode == mode
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                engine.flashMode = mode
                            } label: {
                                Text(mode.rawValue.uppercased())
                                    .font(KomaFont.mono(11, weight: .semibold))
                                    .foregroundStyle(selected ? palette.primaryPillText : palette.inkSecondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(selected ? palette.primaryPillFill : palette.surfaceMuted))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Self-timer selector
                HStack {
                    Text("定时快门")
                        .font(KomaFont.sans(14, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                    HStack(spacing: 6) {
                        ForEach([0, 3, 10], id: \.self) { sec in
                            let selected = engine.timerSeconds == sec
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                engine.timerSeconds = sec
                            } label: {
                                Text(sec == 0 ? "OFF" : "\(sec)S")
                                    .font(KomaFont.mono(11, weight: .semibold))
                                    .foregroundStyle(selected ? palette.primaryPillText : palette.inkSecondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(selected ? palette.primaryPillFill : palette.surfaceMuted))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Divider().overlay(palette.hairline)

                // Viewfinder & Manual Focusing Aids
                VStack(alignment: .leading, spacing: 12) {
                    Text("VIEWFINDER AIDS")
                        .font(KomaFont.mono(10.5, weight: .semibold))
                        .tracking(1.1)
                        .foregroundStyle(palette.inkTertiary)

                    Toggle("三分构图网格", isOn: $appState.showGrid)
                    Toggle("实时水平仪", isOn: $appState.showLevel)
                    Toggle("实时 RGB 直方图", isOn: $appState.showHistogram)
                    Toggle("手动对焦峰值辅助（MF 自动开启）", isOn: $appState.focusPeakingInMF)
                    Toggle("高光过曝斑马纹预警（仅预览）", isOn: $appState.highlightZebraEnabled)
                }

                Divider().overlay(palette.hairline)

                // Export & Archiving
                VStack(alignment: .leading, spacing: 12) {
                    Text("CAPTURE & EXPORT")
                        .font(KomaFont.mono(10.5, weight: .semibold))
                        .tracking(1.1)
                        .foregroundStyle(palette.inkTertiary)

                    Toggle("拍摄后自动存入系统相册", isOn: $appState.autoSaveToPhotos)
                    Toggle("导出保留完整 EXIF 与拍摄时间", isOn: $appState.preserveExifOnExport)
                }

                // Concise iPhone Camera Control Hardware Hint
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "camera.metering.center.weighted")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.amberAccent)
                        Text("CAMERA CONTROL · 硬件控制")
                            .font(KomaFont.mono(10.5, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(palette.inkPrimary)
                    }

                    Text("支持 iPhone 相机控制键轻按滑动切换「胶片配方 / 焦段 / 曝光补偿」，重按或按音量键即可盲拍快门；对焦后在取景框上下滑动亦可微调 EV。")
                        .font(KomaFont.sans(12, weight: .regular))
                        .foregroundStyle(palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(palette.hairline, lineWidth: 0.8))
            }
            .font(KomaFont.sans(14, weight: .medium))
            .foregroundStyle(palette.inkPrimary)
            .tint(palette.amberAccent)
            .padding(20)
        }
        .background(palette.canvas)
    }
}
