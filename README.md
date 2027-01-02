# CherryBox

CherryBox 是一款面向 iPhone 的 ASMR 和同人音声播放器，支持按作品编号（RJ／BJ）整理音频、字幕和角色档案，回顾和分享收听记录。

[Downloads](#downloads) · [功能与使用说明](#功能与使用说明) · [下载与安装](#下载与安装) · [OpenList](#使用-openlist可选) · [备份与换签名](#备份与换签名) · [声明](#声明)

欢迎分享使用 CherryBox 时的感受！

这是我的第一个独立开发作品，目前还有很多不成熟的地方，也在慢慢摸索和完善中。

无论是Bug反馈、功能建议，还是界面与交互方面的意见，都欢迎留言 ♡

[提交意见反馈](https://github.com/charyuyoung-prog/CherryBox/issues/new)

或联系：sophie0918@foxmail.com

## 更新进度（2026年12月29日）

### 1.2.1 更新（2026年12月29日）

- 修复部分问题。
- 真的没有人要返bug给我吗 ⩌⤙⩌ 

[查看 1.2.1 发布说明](https://github.com/charyuyoung-prog/CherryBox/releases/tag/v1.2.1)

### 1.2 更新（2026年12月28日）
- **作品与角色** · 支持手动关联系列作品，自动汇总同一角色的相关作品，区分主演与助演。
- **播放与字幕** · 新增字幕样式、封面动效和本地日语音轨翻译（翻译需 iOS 26 及以上）。
- **消费与收听** · 新增预算管理，支持按收听时长或每小时花费设定目标。

[查看 1.2 发布说明](https://github.com/charyuyoung-prog/CherryBox/releases/tag/v1.2)

更新预告：有查到bug了但是准备攒一攒一起更新。新年快乐！

## Downloads

建议使用 **iOS 26 或更新版本**，以体验原生 Liquid Glass 界面效果。工程最低部署目标为 iOS 17.0，旧版系统兼容性待验证。

[下载 CherryBox 1.2.1 IPA](https://github.com/charyuyoung-prog/CherryBox/releases/download/v1.2.1/CherryPlay-1.2.1-6-unsigned.ipa) · [查看所有版本](https://github.com/charyuyoung-prog/CherryBox/releases) · [查看安装方式](#下载与安装)

**已安装旧版？请先备份，保留旧 App，直接覆盖安装。** [查看更新与备份步骤](#备份与换签名)

## 功能与使用说明

写在前面：大部分位置的封面图（人物/故事）都可以长按后快捷播放。存放文件可以用以下命名格式：
CherryBox 批量扫描资料库时，这几种文件夹名都能识别车牌：

* RJ123456_作品名（推荐）
* RJ123456 作品名 或 RJ123456-作品名
* [RJ123456] 作品名 或 【RJ123456】作品名
* 作品名（RJ123456）
* RJ123456

BJ 同理。没有 RJ/Bj 码的文件，请使用“导入单部作品”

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
- **系列与相关作品** · 手动关联系列作品。同一角色出现过的故事会自动汇总到角色和故事详情页的「相关作品」中。
- **主演与助演** · 在「管理角色与 CV」添加同系列其他作品的主角，对应 CV 会自动加入助演名单。也可单独添加助演 CV。作品详情用颜色区分出演身份，CV 详情可查看助演作品。
- **档案整理** · 故事与人物同步爱心状态，详情页题头可折叠。可在「设定 → 拓展」批量删除作品和角色档案。
- **FLOW 沉浸式浏览** · 以封面为主角，一张张翻看档案。

_角色介绍、关系等个性化档案资料需要自行补充。到「设定 → 首页模块」调整首页。在花名册选择浏览分类（支持长按封面快速播放），或点标题旁的 ✨ 进入档案 FLOW。_

<p align="center">
  <img src="https://github.com/user-attachments/assets/f805d0f6-db97-4976-8436-be9c17564f59" width="180" alt="档案展现示例一">
  <img src="https://github.com/user-attachments/assets/8599b05a-9a8d-43c2-a0d5-2e58babf1c64" width="180" alt="档案展现示例二">
  <img src="https://github.com/user-attachments/assets/901c37cb-eb07-473f-b5ad-0ff4534275de" width="180" alt="档案展现示例三">
</p>

<!-- 1.2 配图位置：系列关联、管理角色与 CV、CV 详情中的助演作品。 -->

### 沉浸式的播放体验

- **五种播放界面** · 默认样式、全屏字幕 A／B／C，以及视频通话风格。支持更换背景图。
- **边听边读** · 默认样式可打开作品附带的台本和其他文档。
- **字幕可点跳、可编辑** · 支持 SRT、VTT、LRC、ASS，轻点台词跳到对应位置，也能在播放器里修改字幕。
- **字幕样式** · 可调整字号和行距，选择默认配色或封面取色。悬浮字幕提供两种新样式。
- **机器翻译** · 在 iOS 26 及以上，可识别本地音轨中的日语对白，翻译为简体中文并将 SRT 字幕保存到音轨所在文件夹。译文仅供参考。
- **专注画面** · 支持封面取色、横屏播放和收起工具栏，也可为封面开启飘花、星闪或疏雨动效。
- **视频播放与记录** · 支持 MP4、MOV、M4V，保留播放进度，播放时长计入作品的收听统计。

_在播放器的样式菜单切换界面。竖屏左滑打开播放队列，右滑查看作品资料和相关作品。长按导航栏播放进度条可展开。_

_在播放器菜单开启「字幕繁转简」，即可用简体显示繁体字幕，原字幕文件会保留。_

<!-- 1.2 配图位置：播放器两侧页面、悬浮字幕与封面动效。 -->

<p align="center">
  <img src="https://github.com/user-attachments/assets/834cdcca-dd67-4465-bc2b-7ac5b75df5c3" width="180" alt="播放体验示例一">
  <img src="https://github.com/user-attachments/assets/c424fdee-901c-4212-9386-8a8a4519415e" width="180" alt="播放体验示例二">
  <img src="https://github.com/user-attachments/assets/e36d2217-d9d6-45a9-846b-199ed7d858d3" width="180" alt="播放体验示例三">
</p>

### 可分享的统计与记录

- **消费与收听回顾** · 查看消费金额、收听时长、排行和日历。
- **预算与收听目标** · 为填过购买信息的作品设定目标，例如听满 60 分钟或每小时花费低于 100 pt。联动统计默认关闭，在「设定 → 拓展」开启「显示 More 页面」后，可到消费统计和收听统计查看。
- **按作品统计出演** · 每部作品的花费由主演 CV 平分，主演角色共享该作花费。主演角色与主演 CV 共享该作评分和收听记录，助演角色与助演 CV 仅作展示。
- **收听记录** · 可在设定中调整听多久才算「听过」。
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

## 下载与安装（两种方式二选一）

> 本页的安装与 OpenList 教程由 AI 生成，依据项目配置和相关官方文档编写。

- **安装 IPA** · 从 [Releases](https://github.com/charyuyoung-prog/CherryBox/releases) 下载 IPA，再任选一种工具自行签名安装。[Sideloadly](https://sideloadly.io/) 和 [AltStore Classic](https://altstore.io/) 可用 Mac 或 Windows 电脑设置。[SideStore](https://docs.sidestore.io/docs/installation/prerequisites) 首次设置需要电脑。
- **从源码安装** · 在 Mac 上用 Xcode 27 打开 [CherryPlay.xcodeproj](CherryPlay.xcodeproj)，等待依赖解析。构建脚本需要 Python 3。在 **Signing & Capabilities** 设置自己的团队和 Bundle ID，然后选中 iPhone 运行。[Apple 真机运行说明](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

免费 Apple 账户签名通常每 7 天需要续签。续签时沿用原 Apple 账户和 Bundle ID 覆盖安装。

## 使用 OpenList（可选）

CherryBox 的在线文件浏览、在线作品导入和音轨在线播放依托 OpenList，需要自行部署或配置可用的 OpenList 服务。只听本地文件时，可以跳过这一步。

在「添加作品 → 从 OpenList 导入」填写站点地址及所需的账号信息。测试连接成功后，即可浏览文件夹并导入作品。[OpenList 配置文档](https://doc.oplist.org/guide/installation/manual)

## 备份与换签名

**建议一开始就把扫描库选在 CherryBox 目录之外。删除 App 会清除其目录内的资料，删前请把源文件和档案备份存到外部文件夹。**

1. **更新前备份** · 在旧版「设定 → 档案备份与恢复」导出个人档案备份，存到 CherryBox 目录之外。原始音视频、字幕和附件请另行保存。
2. **续签或更新** · 保留旧 App，沿用上次安装的 Apple 账户、签名团队和 Bundle ID，为新版 IPA 签名后直接覆盖安装。
3. **更换签名团队或 Bundle ID** · 旧数据不会自动迁移。请保留旧 App，确认新 App 已恢复档案并能播放原文件后，再考虑删除旧 App。
4. **恢复备份** · 在新 App 的「设定 → 档案备份与恢复 → 恢复档案」选取先前导出的备份。如需重新授权，再关联原文件夹。

## 声明

- **独立项目** · CherryBox 为非官方产品，与任何第三方平台、商店或品牌无关联。
- **100% AI 生成声明** · 项目代码与文档由 AI 生成，请自行判断是否适合使用，并妥善保留重要资料。
- **内容说明** · 安装包仅包含播放器，请导入自己有权使用的音声和台本。
