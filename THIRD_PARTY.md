# iOS 0.1.2 开源组件与对应源码

此 iOS 组合发行包遵循 **AGPL-3.0-or-later**。原有 GPL-2.0-or-later
文件保留其授权声明，在本组合中按 GPLv3 与 AGPLv3 的组合条款使用。
桌面版和安卓版的授权声明不因本 iOS 工程引入组件而改变。

## MuPDF 1.28.6

- Copyright 2004-2026 Artifex Software, Inc.
- AGPL-3.0-or-later，完整条款见 `LICENSE-AGPL-3.0`。
- [对应版本的全部上游源码](https://github.com/ArtifexSoftware/mupdf/tree/1.28.6)
  及该版本 `.gitmodules` 中记录的依赖源码。
- 本工程的离线运行包取自官方 npm `mupdf@1.28.6`，发布包 SHA-512 固定在
  `prepare_pdf_engine.py` 中；不会从用户设备下载运行时代码。
- 修改：`prepare_pdf_engine.py` 将 ESM 加载改为接受本地 WASM 字节的
  classic-script 工厂，未修改 MuPDF C/WASM 引擎；修改日期 2026-12-03。
- 所有适配、排版、可见文字过滤和字体映射修复代码随本仓库提供。

如需从 C 源码重新生成上游运行包，在已安装 Emscripten SDK、Node/npm、
GNU make 的构建机中检出固定版本及子模块，再使用上游构建目标：

```sh
git clone --branch 1.28.6 --recurse-submodules https://github.com/ArtifexSoftware/mupdf.git
cd mupdf
make wasm
```

构建规则位于该版本 `platform/wasm/Makefile` 和
`platform/wasm/tools/build.sh`。本工程使用官方发布包时，由校验后的
包生成相同接口的本地适配文件；也可以修改准备脚本使用自行编译的包。

## ZIPFoundation 0.9.19

- Copyright (c) 2017-2024 Thomas Zoechling (https://www.peakstep.com)
- MIT，完整条款见 `Resources/ZIPFoundation-LICENSE`。
- [固定版本源码](https://github.com/weichsel/ZIPFoundation/tree/0.9.19)。

应用内“关于”可阅读组合许可证、原有 GPL 许可证及 ZIPFoundation MIT
许可证，并复制项目源码地址。签名由使用者自己的工具完成，发行包没有
嵌入作者签名密钥或限制修改后的应用安装。

