# 拾题

拾题是一款面向高三学生的 macOS 英语复习工具。学生可以把试卷、答题卡和错题保存在本机，按失分原因做每日练习，通过七天学习单和成绩周报回看订正效果。首次体验可从左下角打开独立演示题库。

## 安装与更新

从 [最新正式版](https://github.com/Conlin-Git/EnglishStudyMac/releases/latest) 下载 **Shiti-macOS-arm64.zip**，解压后将 **拾题.app** 放入「应用程序」。需要配备 Apple 芯片的 Mac，以及 macOS 14 或更高版本。当前安装包采用本地临时签名，尚未经过 Apple 公证。

从 1.7 起，可在应用菜单选择「检查更新…」。启动时每隔至少 24 小时也会检查一次。确认安装后，拾题会下载正式版，核对 SHA-256、应用标识、版本和签名完整性，再原位替换并重新打开。题库独立保存在本机的 Application Support 中。1.7 用户升级到 Apple 芯片专版时，可在更新提示中点「查看发布页」，下载并替换一次。1.7.1 起支持在应用内直接安装后续版本。

## 本地开发

使用支持 Swift 5.9 及以上的 Xcode 工具链，在 macOS 上运行：

```sh
swift test
zsh Packaging/build.zsh
```

构建会生成仅含 arm64 架构的 `dist/拾题.app` 和 `dist/Shiti-macOS-arm64.zip`。发布时以 `Packaging/Info.plist` 中的短版本号创建对应的 `vX.Y` 标签，将 ZIP 作为同名附件上传到该标签的 GitHub 正式版。自动更新会读取 GitHub 返回的附件摘要。
