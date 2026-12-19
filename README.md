<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/icon-dark.png">
    <img src="docs/assets/icon.png" width="100" height="100" alt="微光应用图标">
  </picture>

# 微光 · Glimmer

在 iPhone 上阅读漫画和图文、播放视频。打开书架，从上次停下的地方继续。

<img alt="18+ 仅限成年人" src="https://img.shields.io/badge/18%2B-仅限成年人-B42339?style=flat-square">
<img alt="iOS 26+" src="https://img.shields.io/badge/iOS-26%2B-24292F?style=flat-square">
<a href="LICENSE"><img alt="GPLv3" src="https://img.shields.io/badge/License-GPLv3-6856B9?style=flat-square"></a>

[下载最新版](https://github.com/iPikomi/Glimmer/releases/latest)　·　[从源码构建](#从源码构建)　·　[反馈问题](https://github.com/iPikomi/Glimmer/issues)

</div>

> [!WARNING]
> **仅限年满 18 岁且达到所在地法定成年年龄的用户。** 部分第三方页面可能包含成人内容。仅可在当地法律允许的地区使用，请遵守当地法律和原站的使用条款。

## 阅读与播放

一次搜索多个来源，把喜欢的内容加入书架。收藏和进度保存在设备上，部分内容支持离线阅读或播放。播放器支持画中画、倍速和双语字幕。选用第三方翻译服务时，字幕文本会发送到你配置的服务。

<p align="center"><img src="docs/assets/icons.png" width="540" alt="九款可在外观设置中切换的应用图标"></p>

## 安装

在 [Releases](https://github.com/iPikomi/Glimmer/releases) 下载未签名的 IPA，使用自己的证书重新签名后安装。需要 iOS 26 或更高版本。

### 从源码构建

在装有 Xcode 26 或更高版本的 Mac 上执行以下命令。真机运行时，在 Xcode 中选择自己的开发团队并设置唯一的 Bundle ID。

```sh
brew install xcodegen
xcodegen generate
open Glimmer.xcodeproj
```

## 版权与责任

微光由设备直接访问第三方原始页面或接口。文字、图片、音视频等内容由原站提供，权利归各自权利人所有。项目不运营这些站点，也不托管其媒体内容。软件许可不授予任何第三方内容的使用权，请勿擅自下载、复制或传播。

项目维护者无法控制原站内容及其变更，对其准确性、合法性和可用性不作保证。在适用法律允许的范围内，维护者不对使用第三方内容造成的损失承担责任。法律规定不得免除的责任不受影响。

如认为项目涉及侵权，请通过 [Issues](https://github.com/iPikomi/Glimmer/issues) 提供相关文件路径或页面地址和权利说明，以便核查处理。请勿公开个人证件或敏感图片。

## 许可与致谢

微光采用 [GNU GPL v3.0](LICENSE)（GPL-3.0-only）。第三方代码保留各自的[许可与版权声明](Notices)。

感谢 [jm-boom](https://github.com/ppxb/jm-boom) 的早期实现和 [SwiftSoup](https://github.com/scinfu/SwiftSoup) 的 HTML 解析支持。
