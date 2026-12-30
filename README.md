# moye-macos

墨页是面向 Apple Silicon Mac 的原生笔记应用，支持 PDF、HTML 和网址导入、手写批注、Markdown 与 LaTeX 排版、双链和思维导图。Codex 研读需要本机安装并登录 Codex CLI。

## 下载构建

打开 [GitHub Actions](https://github.com/ddcgP/moye-macos/actions/workflows/dmg.yml)，进入成功的运行，在 Artifacts 下载 Moye-macOS-arm64。解压后包含 DMG 和 SHA-256 校验文件。推送 main 分支、推送 v 开头的标签或手动运行均会触发构建。

## 本机编译

运行环境为 macOS 14 或更新版本的 Apple Silicon Mac。安装 Xcode 或 Command Line Tools 后，在仓库根目录运行 `./build.sh`。构建结果位于 `dist/`。

构建使用临时签名，未使用 Apple Developer ID 或公证。macOS 可能阻止下载的应用启动。已有固定签名的本机安装请勿直接用此包覆盖，以免影响输入监控等授权。发布流程不会上传个人签名证书、私钥或笔记库。

第三方排版组件 MathJax 和 marked 的许可文件位于 InkNotes/Typeset。
