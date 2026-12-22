# CherryBox

CherryBox 是一款IOS上的音声播放器，支持按作品编号（RJ／BJ）整理收藏。专注多样化的档案展示、沉浸式播放，以及可回顾、可分享的收听记录。

[Downloads](#downloads) · [功能与使用说明](#功能与使用说明) · [下载与安装](#下载与安装) · [OpenList](#使用-openlist可选) · [备份与换签名](#备份与换签名) · [声明](#声明)

欢迎分享使用 CherryBox 时的感受！

这是我的第一个独立开发作品，目前还有很多不成熟的地方，也在慢慢摸索和完善中。

无论是Bug反馈、功能建议，还是界面与交互方面的意见，都欢迎留言 ♡
**
p.s.因为开发过程中使用的手机屏幕是promax，只考虑到了大屏幕的舒适度。因此希望能得到小屏幕手机显示比例相关的反馈！
**
[提交意见反馈](https://github.com/charyuyoung-prog/CherryBox/issues/new)

## Downloads

建议使用 **iOS 26 或更新版本**，以体验原生 Liquid Glass 界面效果。工程最低部署目标为 iOS 17.0，旧版系统兼容性待验证。

[下载 CherryPlay 1.1 IPA](https://github.com/charyuyoung-prog/CherryBox/releases/download/v1.1-build2/CherryPlay-1.1-2-unsigned.ipa) · [查看所有版本](https://github.com/charyuyoung-prog/CherryBox/releases) · [查看安装方式](#下载与安装)

## 功能与使用说明

### 灵活的文件管理

- **作品资料集中管理** · 音轨、字幕、台本、图片和附件都归在对应作品下。
- **自动识别与原地管理** · 扫描时识别 RJ／BJ 编号。源文件留在原处，可重扫或重新关联。
- **按喜好整理作品内音轨** · 支持按文件夹批量管理。曲目可从作品清单隐藏，源文件仍保留，也可单独收藏到自建的音轨列表。
- **本地与线上自由切换** · 同一部作品可切换本地文件与 OpenList，累积收听记录。旧记录也可手动匹配到当前音轨。
- **轻量档案备份** · 作品与人物资料可导出复用，收听记录可打包留存。

_从「添加作品 → 扫描资料库」入库，再到作品详情整理音轨或切换来源。导出与备份在「设定 → 档案备份与恢复」。_

_用苹果自带的「文件」App 存放和管理源文件即可。建议一开始就把存放点和扫描库选在 CherryBox 目录之外。删除 App 会清除其目录内的资料，删前请把源文件和档案备份存到外部文件夹。_

### 多样化的档案展现

- **首页多款模板** · 选择自己喜欢的呈现方式。
- **多视角浏览** · 按作品、角色、CV 或社团查看关联档案。
- **FLOW 沉浸式浏览** · 以封面为主角，一张张翻看档案。

_角色介绍、关系等个性化档案资料需要自行补充。到「设定 → 首页模块」调整首页。在花名册选择浏览分类（支持长按封面快速播放），或点标题旁的 ✨ 进入档案 FLOW。_

<p align="center">
  <img src="https://github.com/user-attachments/assets/f805d0f6-db97-4976-8436-be9c17564f59" width="180" alt="档案展现示例一">
  <img src="https://github.com/user-attachments/assets/8599b05a-9a8d-43c2-a0d5-2e58babf1c64" width="180" alt="档案展现示例二">
  <img src="https://github.com/user-attachments/assets/901c37cb-eb07-473f-b5ad-0ff4534275de" width="180" alt="档案展现示例三">
</p>

### 沉浸式的播放体验

- **五种播放界面** · 默认样式、全屏字幕 A／B／C，以及视频通话风格。支持更换背景图。
- **边听边读** · 默认样式可打开作品附带的台本和其他文档。
- **字幕可点跳、可编辑** · 支持 SRT、VTT、LRC、ASS，轻点台词跳到对应位置，也能在播放器里修改字幕。
- **专注画面** · 封面取色、横屏播放，播放器工具栏可随时收起。
- **视频播放与记录** · 支持 MP4、MOV、M4V，保留播放进度，播放时长计入作品的收听统计。

_在播放器的样式菜单切换界面。竖屏右滑进入播放列表。长按导航栏播放进度条可展开。_

_繁体字幕转简体。在「设定 → 播放与统计」的「播放与字幕」里开启「字幕显示为简体」，播放时会自动把繁体字幕显示为简体，原字幕文件照常保留。_

<p align="center">
  <img src="https://github.com/user-attachments/assets/834cdcca-dd67-4465-bc2b-7ac5b75df5c3" width="180" alt="播放体验示例一">
  <img src="https://github.com/user-attachments/assets/c424fdee-901c-4212-9386-8a8a4519415e" width="180" alt="播放体验示例二">
  <img src="https://github.com/user-attachments/assets/e36d2217-d9d6-45a9-846b-199ed7d858d3" width="180" alt="播放体验示例三">
</p>

### 可分享的统计与记录

- **消费与收听回顾** · 查看消费金额、收听时长、排行和日历。
- **图文月度与年度总结** · 用封面、图表和主题排版呈现，方便导出留存。
- **收藏夹与音轨播放列表** · 按主题收藏作品、跨作品整理音轨，两者都能写下感想。
- **多款 Repo 模板** · 直接引用收藏夹短评，生成作品小票或感想合集。

_在统计页查看并导出总结。平时把短评写进收藏夹，制作 Repo 时直接引用。_

<p align="center">
  <img src="https://github.com/user-attachments/assets/6e8649e8-5ec4-4203-9c94-e9418eb8d6cf" width="180" alt="统计与记录示例一">
  <img src="https://github.com/user-attachments/assets/b903147e-5f0b-468d-b26e-c55b5eb7c59d" width="180" alt="统计与记录示例二">
  <img src="https://github.com/user-attachments/assets/9c2bdc60-c5b1-4a2c-a6aa-499f1cc3ff7a" width="180" alt="统计与记录示例三">
</p>

### 自定义的隐私保护

- **全局封面隐藏** · 支持毛玻璃、模糊玻璃和猫狗贴纸三种样式。
- **作品名灵活显示** · 可隐藏作品名，也可换成 RJ／BJ 编号。
- **樱桃悬浮球** · 快捷遮挡封面、切换作品名显示或停止播放。
- **锁屏、切换器与扬声器保护** · 可遮挡锁屏封面和切换器画面，也可开启设备扬声器静音保护。

_到「设定 → 外观与隐私」选择保护方式。需要临时切换时，点开樱桃悬浮球。_

## 下载与安装

> 本页的安装与 OpenList 教程由 AI 生成，依据项目配置和相关官方文档编写。

- **安装 IPA** · 从 [Releases](https://github.com/charyuyoung-prog/CherryBox/releases) 下载 IPA，再任选一种工具自行签名安装。[Sideloadly](https://sideloadly.io/) 和 [AltStore Classic](https://altstore.io/) 可用 Mac 或 Windows 电脑设置。[SideStore](https://docs.sidestore.io/docs/installation/prerequisites) 首次设置需要电脑。
- **从源码安装** · 在 Mac 上用 Xcode 27 打开 [CherryPlay.xcodeproj](CherryPlay.xcodeproj)，等待依赖解析。构建脚本需要 Python 3。在 **Signing & Capabilities** 设置自己的团队和 Bundle ID，然后选中 iPhone 运行。[Apple 真机运行说明](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

免费 Apple 账户签名通常每 7 天需要续签。续签时沿用原 Apple 账户和 Bundle ID 覆盖安装。

## 使用 OpenList（可选）

CherryBox 的在线文件浏览、在线作品导入和音轨在线播放依托 OpenList，需要自行部署或配置可用的 OpenList 服务。只听本地文件时，可以跳过这一步。

在「添加作品 → 从 OpenList 导入」填写站点地址及所需的账号信息。测试连接成功后，即可浏览文件夹并导入作品。[OpenList 配置文档](https://doc.oplist.org/guide/installation/manual)

## 备份与换签名

**建议一开始就把扫描库选在 CherryBox 目录之外。删除 App 会清除其目录内的资料，删前请把源文件和档案备份存到外部文件夹。**

- **续签或更新** · 沿用原 Apple 账户和相同的 Bundle ID 覆盖安装，保留旧 App。更换签名团队或 Bundle ID 后，原 App 的数据不会自动迁移。
- **先导出备份** · 在「设定 → 档案备份与恢复」导出轻量备份，妥善保管。原始音视频、字幕和附件请另行保留。
- **恢复备份** · 在新 App 的「设定 → 档案备份与恢复」选取先前导出的备份。恢复后，如本地文件夹需要重新授权，再重新关联原文件夹。

## 声明

- **独立项目** · CherryBox 为非官方产品，与任何第三方平台、商店或品牌无关联。
- **100% AI 生成声明** · 项目代码与文档由 AI 生成，请自行判断是否适合使用，并妥善保留重要资料。
- **内容说明** · 安装包仅包含播放器，请导入自己有权使用的音声和台本。
