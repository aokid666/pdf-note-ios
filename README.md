# 留白笔记 iOS 移植工程

目标：对齐 Android 0.4 已有功能，优先 iPad / Apple Pencil，兼容 iPhone；最低 iOS / iPadOS 17。

**当前是源码工程，不是已验收的 iOS 安装包。** Windows 宿主已通过 10 项通用模型测试和 13 项界面场景检查。Swift/UIKit/PDFKit/WebKit 尚未经过 Xcode 编译、iOS 模拟器及真机验证，不能据此承诺已经与安卓版等价。项目中的原生 XCTest 是待运行测试，不计入通过数量。

## 编译与签名分别做什么

你已有的工具可用于给生成后的 IPA 签名及每 7 天续签。该工具不能代替 Xcode 把源码编译为 iOS App。本工程准备了 macOS 云端构建流程，成功后产出 `NoteLab-unsigned.ipa`，再交给你的工具签名。

目前没有上传任何源码到远端，也没有请求 Apple ID、签名证书或密钥。笔记、PDF、个人配置不会包含在上传的项目中。

## 已编写的功能与验收状态

| Android 0.4 基线 | iOS 工程实现 | 目前的验证 |
|---|---|---|
| PDF 打开、页码、缩放、惯性滚动 | PDFKit 原生渲染桥接；可滚动编辑画布 | 原生 PDF 引擎和触控惯性待 iOS 验收 |
| 压力笔、高亮、整笔擦除、文字 | Canvas 对象与压力记录、原生事件桥接容器 | 宿主合成笔事件、实时引用擦除通过；Apple Pencil 真实事件待验收 |
| 单指选择、框选、移动、删除及撤销 | 对象选择框、移动和删除操作、跨文档操作归属 | 模型/部分界面通过；iOS 指笔混合手势待验收 |
| 四边拖动扩页，当前 / 全部 / 指定页 | 拖动缩略图四边及页码范围 | 坐标模型通过；iOS UI 待验收 |
| 留白插入、移动、调高、折叠、删除 | 预览框、位置和高度手柄、长按菜单 | 坐标模型、插入和撤销界面通过；跨续纸拖动待验收 |
| 留白边框预览、颜色、粗细及导出显示 | 页面实时预览与取消恢复 | 已编写，原生端待验收 |
| 方格 / 横线 / 空白、间距、深浅 | 与 Android 相同页面纸张属性 | 已编写，iOS 绘制待验收 |
| 内容折叠及记忆 | 隐藏范围、右侧 + / −、删除折叠 | 模型和界面折叠通过 |
| A4 上下 / 左右连续，纸张横向 / 纵向 | 来源条带连续排版，保留原页和对象身份 | 连续覆盖、方向切换、UI 页数通过；原生导出尺寸另有待运行 XCTest |
| 标签、文档库、双屏、拖动分隔线 | 共享工具栏、两屏独立文档与滚动 | 库搜索、标签/分屏宿主检查通过；iPhone / iPad 真机排版待验收 |
| 缩略页、专注模式 | 纸张预览与工具栏收起 | 已编写，待原生验收 |
| 区域摘录、留白 / 非留白放置 | 来源框选、拖到另一屏或复制后点目标 | 宿主框选/插入通过；iOS 实际拖动待验收 |
| 同组多引用、双向跳转 | 来源锚点及引用集合、定位框和列表 | 模型通过；实际 iOS 跳转/缩略预览待验收 |
| 来源数量、颜色、左右位置、防重叠 | 可配置标记及错开布局 | 已编写，待原生验收 |
| 静态截图 / 实时双向笔迹 | 静态 PNG 或直接编辑来源对象 | 宿主实时书写、擦除通过；真机即时刷新待验收 |
| 删除摘录时清理配套留白 | 删除与恢复合并为一次历史操作 | 宿主检查通过 |
| 自动保存和 `.xapnote` 关联集合 | 原生原子保存、ZIPFoundation 导入导出、导入重分配 ID | 格式/坐标模型通过；原生 ZIP 往返未运行 |
| 图像 PDF 导出选项 | 原生流式 PDF，扩展 / 留白 / 边框 / 当前纸张选项 | 已编写；PDFKit 独立读取测试待运行 |

安卓版尚未完成的桌面 `.xopp` 互通、OCR、原 PDF 文字编辑/彻底清除/去水印、跨来源页折叠、三屏及更多分屏、完整反馈包，没有被列作本次 iOS 对齐基线。

## macOS 本机构建

需要 Xcode、iOS SDK、一个可用 iPad 模拟器、Node 22 或以上、Python 3、XcodeGen 2.43.0 或兼容版本。先选中 Xcode Command Line Tools，然后在本目录运行：

```sh
bash build-ios.sh
```

流程先运行通用测试、打包离线编辑脚本、生成 Xcode 工程、解析固定版本 ZIPFoundation、执行 iPad 模拟器 XCTest，成功后才编译 arm64 设备版并打包 `build/NoteLab-unsigned.ipa`。任一步失败都不会把失败结果当成可安装包交付。

## 不购买 Mac 的云端构建

把本目录内容放到一个你授权的 GitHub 仓库**根目录**，保留隐藏目录 `.github`。在仓库 Actions 中运行 `iOS build`，成功后下载 `NoteLab-unsigned-ipa` 产物。

本地已经准备了工作流，但尚未上传、运行或验证。GitHub macOS runner 和依赖下载是否可用、账号 Actions 权限和额度，都要在实际授权的仓库中确认。工作流不需要 Apple ID 或签名密钥。

## 验证命令

```sh
node --test Tests/*.test.mjs
python3 bundle.py
node --check Web/editor.js
```

可选宿主界面回归：安装 Playwright 后运行 `node test-ui.cjs`。可用 `PLAYWRIGHT_MODULE` 指定已有模块、`TEST_BROWSER` 指定已有测试浏览器。本次在 Windows 的 Edge 无界面进程中执行，以固定 PDF 渲染图和内存原生桥接替身作为输入；不是 iOS 模拟器或 Safari / WebKit 验证。

## 真机验收前不能跳过的步骤

生成可签名 IPA、安装与冷启动；导入真实 PDF 与 Android 关联集合；Apple Pencil 压力/掌触/双指滚动；大文档反复滚动的内存占用；横竖屏与分屏位置；留白移动/调高/撤销；A4 所有方向；来源和引用两侧编辑擦除；静态冻结；关联缩略图；保存重开、导入 ID 隔离、PDF 导出尺寸/页序/画面及系统分享。

## 工程说明

UIKit + PDFKit 处理 iOS 文件与 PDF，WKWebView 加载包内离线编辑器。无远程网页、无 API 服务依赖。数据与 Android 0.4 的 `pdf-note-tablet` v2 字段保持一致，兼容目标需要在两端实际交换笔记包验收。

GPL-2.0-or-later，见 LICENSE。ZIPFoundation 0.9.19 由 Swift Package Manager 下载，使用 MIT 协议并保留其资源/隐私清单。工程不包含签名私钥，也未打包用户 PDF 或 Notein 资产。

实现依据：[Apple WKWebView 本地资源加载](https://developer.apple.com/documentation/webkit/wkwebview/loadfileurl(_:allowingreadaccessto:))、[ZIPFoundation 0.9.19](https://github.com/weichsel/ZIPFoundation/tree/0.9.19)、[XcodeGen 项目规范](https://github.com/yonaskolb/XcodeGen/blob/2.43.0/Docs/ProjectSpec.md)。
