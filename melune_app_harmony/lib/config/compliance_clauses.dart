/// Canonical 8-clause MELUNE open-source compliance & legal disclaimer
/// shared identically across:
/// 1. Startup blocking confirmation modal (`startup_modals.dart`)
/// 2. Mobile / Tablet / Car / TV Settings -> About (`settings_panel_tab.dart`)
/// 3. PC Desktop Settings -> About (`pc_settings_view.dart`)
///
/// 1:1 aligned with original MELUNE v2.9.1 `ComplianceDisclaimerModal.vue`.
const String kMeluneGithubRepoUrl = 'https://github.com/HaydenXue/puretone';

typedef MeluneComplianceClause = ({String title, String body});

const List<MeluneComplianceClause> kMeluneComplianceClauses = [
  (
    title: '1. 开源学习与永久免费定位',
    body:
        '弥音 · MELUNE 由独立开发者 Hayden Xue (@HaydenXue) 基于 GNU GPL-3.0 协议开源发布，仅面向跨平台移动端音频架构、Jetpack Media3 与 Liquid Glass 交互美学技术学习交流。本软件永久免费、无任何广告、无付费墙或商业化变现。',
  ),
  (
    title: '2. 严禁倒卖、收费分发与商业利用',
    body:
        '严禁任何个人或组织将弥音安装包、源码、定制修改版、插件源或下载教程打包倒卖、付费解锁、会员代购或用于任何商业引流与盈利活动。弥音官方仅通过 GitHub 免费开源发布，任何收费渠道均为盗卖欺诈，请勿轻信并欢迎举报。',
  ),
  (
    title: '3. 纯端侧直连与零资源托管声明',
    body:
        '本软件为完全运行于您本地设备的纯客户端工具，开发者不架设、不运营任何音乐中转或资源服务器，亦不存储、上传、分发或提供任何受著作权保护的音频、歌词或封面文件。所有网络请求均由您的设备直接发起。',
  ),
  (
    title: '4. 知识产权归属与支持正版原则',
    body:
        '软件内检索、展示与播放的曲目音频、歌词文本、专辑封面、评论及平台权益，其全部知识产权均归属于原音乐平台、唱片公司及合法著作权人所有。请尊重创作者并支持正版音乐服务，测试评估产物请于 24 小时内从个人设备中清除。',
  ),
  (
    title: '5. 扩展生态（melune-ext/v1）独立性与用户自主免责',
    body:
        '弥音主程序核心保持纯净合流，不内置第三方音源抓取、下载或自动化脚本；所有扩展均运行于受限的 melune-ext/v1 沙盒中，且仅在您手动安装与主动启用后按需运行。无论使用官方示例源或任意第三方社区插件，引发的账号风险、版权争议与合规责任均由用户与对应插件作者自行承担，与弥音作者无涉。',
  ),
  (
    title: '6. 隐私保护与本地数据边界',
    body:
        '弥音 · MELUNE 绝不收集、上报或追踪任何用户个人信息、登录凭据或听歌行为日志。您的账号会话通过系统加密隔离于本机沙盒中；导出的 JSON 备份亦严格排除所有登录 Cookie 与 Token。',
  ),
  (
    title: '7. GPL-3.0 开源许可与“按原样提供”责任限制',
    body:
        '本软件按 GNU GPL-3.0 许可证“按原样（AS-IS）”提供，不附带任何明示或默示担保。在适用法律允许的最大范围内，作者及贡献者不对使用本软件或任何扩展产生的直接、间接、附带或衍生损害承担法律责任。',
  ),
  (
    title: '8. 版权权利人通知与 24 小时快速下架通道',
    body:
        '我们高度重视知识产权保护。若任何音乐平台、著作权人或第三方认为本项目的代码引用、接口适配或文档内容侵犯了您的合法权益，请携带权属证明通过 GitHub 仓库 Issue 或公开联系渠道通知作者，我们将在核实后的 24 小时内立即删除或下架相关内容。',
  ),
];
