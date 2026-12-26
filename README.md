<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Koma App Icon" />
</p>

<h1 align="center">Koma</h1>

<p align="center">
  面向 iOS 18+ 的原生胶片模拟相机与非破坏性暗房应用
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <sub>iOS 18+ · Swift 6 · AVFoundation &amp; Metal · ProRAW / .cube 3D LUT</sub>
</p>

---

**Koma** 基于 Swift 6、SwiftUI、AVFoundation、Metal 与 Core Image 构建，将实体相机的操控手感、胶片色彩科学以及克制的画廊级暗房体验融合为一套流畅的原生拍摄工作流。

## 核心特性

- **暖白画廊 / 暗房双壳主题**：在温润纸白画廊（`galleryLight`）与低眩光暗房（`darkroom`）之间一键切换；底部悬浮胶囊导航串联 **Shoot（拍摄）**、**Style（胶片库）** 与 **Roll（胶卷暗房）** 三大核心工作流。
- **8 款内置胶片配方 + `.cube` 3D LUT**：涵盖 Classic Chrome、Nostalgic Neg.、Color Negative、Tungsten（含红色光晕）与 Monochrome 黑白胶片；支持自由新建与编辑自定义配方（曝光、对比度、饱和度、色温色调、高光/阴影、褪色、胶片颗粒、光晕、暗角），并支持导入第三方 `.cube` 3D LUT。
- **全手动操控与专业取景辅助**：精密拨盘调节 **EV**、**ISO**、**快门速度（SS）**、**白平衡（WB）** 与 **手动对焦（MF）**，搭配实时 **峰值对焦（Focus Peaking）**、**高光斑马纹（Highlight Zebra）**、实时直方图与动态水平仪。
- **横竖屏方向自适应 & iOS 18 Camera Control**：基于 `AVCaptureDevice.RotationCoordinator` 自动校准前后置镜头传感器方向，确保预览、成片与点击对焦坐标在横竖屏下精准一致；原生集成 iPhone 硬件 **Camera Control**，快捷切换胶片配方与拍摄参数。
- **ProRAW / RAW / HEIF 多格式拍摄**：按当前镜头能力自动探测，支持 Apple ProRAW、Bayer RAW 与 HEIF 输出。
- **非破坏性暗房、EXIF 保留导出与印刷级相框工坊**：在 Roll 暗房中随时无损切换或微调胶片配方，导出 HEIC / JPEG 时完整保留机身型号、焦距、曝光参数与拍摄时间等 EXIF 元数据；内置印刷级相框工坊，提供 **画廊留白（Gallery Mat）**、**参数铭牌（EXIF Plate）**、**拍立得（Polaroid）** 与 **日期水印（Date Stamp）** 多种版式。

### 内置胶片配方

| 代号 | 配方名称 | 基底风格 | ISO |
| :---: | :--- | :--- | :---: |
| `GR` | **RICOH** | Classic Chrome | 200 |
| `NN` | **Aurea** | Nostalgic Neg. | 160 |
| `CC` | **Nino Neg** | Classic Chrome | 400 |
| `P4` | **Portra 400** | Color Negative | 400 |
| `8T` | **Cine 800T** | Tungsten（含红色光晕） | 800 |
| `4H` | **Pro 400H** | Color Negative | 400 |
| `G2` | **Gold 200** | Nostalgic Neg. | 200 |
| `TX` | **Tri-X 400** | Monochrome | 400 |

## 工程目录

```text
Koma/
├── project.yml                  # XcodeGen 工程描述（生成 Koma.xcodeproj 的唯一真源）
├── docs/                        # README 展示资源
├── KomaApp/                     # iOS 主应用 Target（SwiftUI、AVFoundation、Metal 实时取景）
│   ├── App/                     # 应用入口与全局 AppState
│   ├── Camera/                  # CameraEngine、MetalPreviewView、水平仪与相册服务
│   ├── Config/                  # Base.xcconfig 与 Local.xcconfig.example（Local.xcconfig 已忽略）
│   ├── DesignSystem/            # 双主题色彩令牌、胶卷筒视觉、精密拨盘与直方图组件
│   ├── Resources/               # Assets 资源与 Info.plist
│   └── Views/                   # Shoot、Style、Roll、暗房详情与相框工坊视图
└── Packages/
    └── KomaCore/                # 纯 Swift 6 核心包（Core Image 渲染管线、LUT 解析、EXIF/相框、本地存储）
```

## 环境要求

- macOS 与 **Xcode 16.0+**（Swift 6.0）
- **iOS 18.0+** 运行目标
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）

## 本地签名配置（`Local.xcconfig` / SignPulse）

个人签名信息通过已被 `.gitignore` 忽略的 `KomaApp/Config/Local.xcconfig` 注入（由 `Base.xcconfig` 自动可选引入），避免泄露 Team ID 与个人 Bundle ID。

1. 复制本地配置模板并填写你的 Bundle ID 与 Apple Development Team ID：
   ```bash
   cp KomaApp/Config/Local.xcconfig.example KomaApp/Config/Local.xcconfig
   ```
   编辑 `KomaApp/Config/Local.xcconfig`：
   ```xcconfig
   KOMA_BUNDLE_ID = com.yourname.koma
   KOMA_DEVELOPMENT_TEAM = YOUR_TEAM_ID
   ```
2. 生成 Xcode 工程：
   ```bash
   xcodegen generate
   ```
3. 在 Xcode 中打开 `Koma.xcodeproj` 编译运行到真机；若使用免费个人 Apple ID，可将生成的 `Koma.xcodeproj` 添加到 [SignPulse](https://github.com/hugh-zhan9/SignPulse)，实现 7 天有效期的自动无线续签。

## 构建与单元测试

运行 `KomaCore` 单元测试：

```bash
swift test --package-path Packages/KomaCore
```

生成 Xcode 工程并执行免签名 iOS 编译检查：

```bash
xcodegen generate
xcodebuild -project Koma.xcodeproj -scheme Koma -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```
