// 弥音桌面卡片 v5 · 沉浸式封面
//
// 卡面不再是一块深灰底板 + 小方图，而是「封面铺满整张卡」：
//   封面 Image 撑满 100%×100%，objectFit Cover，卡片圆角裁切；
//   之上盖一层从透明到黑的竖向渐变做压暗，保证歌名/控键在任何封面上都看得清；
//   歌名/艺人/播控键直接浮在封面上，播控沿用「白色实心圆 + 深色三角」。
// 注意：卡片里的封面是 formImages 交过来的临时图，只能用 Image 组件按 memory:// 取，
// Stack/Column 的 backgroundImage 读不到这条链路（实测永远是空的），所以封面必须是
// Stack 的第一个子节点，而不是背景属性。
//
// 1*2 / 2*2 / 2*4 / 4*4 共用这套语言，只是元素疏密不同。

const CARD_TOP: string = '#3D3D3F';
const CARD_BOT: string = '#343436';
const CARD_RADIUS: number = 16;
/**
 * 心跳判活窗口。主应用播放中 2s 一次、暂停时降到 8s 一次，
 * 这里取 12s：覆盖两种节拍，又能在 App 真被杀之后十几秒内让卡片收敛回 ▶。
 */
const HEARTBEAT_ALIVE_MS: number = 12000;

const TEXT: string = '#FFFFFF';
const SUB: string = '#E8E8EC';
const LYRIC: string = '#D7D7DC';

const TRACK: string = '#4DFFFFFF';
const BAR_FILL: string = '#FFFFFF';

// 压暗渐变的三档透明度：顶部几乎不动、中段半压、底部压到 78%，文字落在最暗区
const SCRIM_CLEAR: string = '#00000000';
const SCRIM_MID: string = '#00000040';
const SCRIM_DEEP: string = '#000000C7';

@Entry
@Component
struct MeluneCard {
  @LocalStorageProp('dimension') dimension: number = 2;
  @LocalStorageProp('title') title: string = '弥音';
  @LocalStorageProp('artist') artist: string = '';
  @LocalStorageProp('lyric') lyric: string = '';
  @LocalStorageProp('cover') cover: string = '';
  @LocalStorageProp('playing') playing: boolean = false;
  @LocalStorageProp('progress') progress: number = 0;
  @LocalStorageProp('timeText') timeText: string = '';
  // 主应用心跳时间戳（播放中每 2s、暂停降频到 8s 回推一次）。点击那一刻比一下就能知道 App 在不在跑。
  @LocalStorageProp('hb') @Watch('onPulse') hb: number = 0;
  // 卡片扩展进程判活的结果：1 = App 不在（点击时公共事件没人收）
  @LocalStorageProp('dead') @Watch('onDead') dead: number = 0;
  // 没有封面时的兜底底色：由封面主色算出（App 侧取色，随 payload 推下来）
  @LocalStorageProp('tintTop') tintTop: string = CARD_TOP;
  @LocalStorageProp('tintBot') tintBot: string = CARD_BOT;

  /** 上一次点击（method + 时间）。App 不在时靠它把这次点击补成 router 拉起。 */
  private tapMethod: string = '';
  private tapAt: number = 0;

  // 播控按下的即时反馈：-1 = 跟真实数据，1 = 乐观显示「暂停」，0 = 乐观显示「播放」
  // 卡片是数据驱动、点完要等 App 推回来才变图标（几百毫秒），先本地翻一下手感就是「秒响应」。
  @State optPlaying: number = -1;
  private optAt: number = 0;

  // 真实收藏态：App 内「我喜欢」的状态由 Web 经 setFavoriteState 交到原生，
  // 再随卡片 payload 的 fav 推下来（1 = 已收藏）。这是权威值。
  @LocalStorageProp('fav') @Watch('onFav') fav: number = 0;

  // 卡面上的喜欢状态（实心/空心）。点下去先就地翻面（-1 = 跟真实数据，0 = 乐观未收藏，1 = 乐观已收藏），
  // 等真实 fav 推回来再交还给权威值；这样既能秒响应，也不会和 App 内的收藏打架。
  @State favLocal: number = -1;
  /** 乐观收藏态按下时刻：用来在「App 一直没回推」时把红心交还给真实值，别一直骗用户 */
  private favAt: number = 0;

  /**
   * 按下反馈：卡片环境不支持 onTouch（编译期 'onTouch' can't support form application），
   * 拿不到「按下」这一刻，所以用「乐观态 + 数据回来」当两端做一个线性缩放脉冲：
   * 点下去缩到 0.9、图标同步翻转，App 把真实状态推回来后弹回 1。
   */
  private scaleOf(id: string): number {
    if (id === 'play') {
      return this.optPlaying >= 0 ? 0.9 : 1;
    }
    return 1;
  }

  /** 每次数据推下来（hb 变）都看一眼：乐观态该不该交还给真实数据 */
  onPulse(): void {
    // 收藏的乐观态没有自己的回推信号（Web 只推 fav，值没变时不会触发 onFav），
    // 所以借这条心跳当「过了多久」的时钟：等过 1.2s 还没等到真值，就把红心交还真实 fav。
    if (this.favLocal >= 0 && Date.now() - this.favAt > 1200) {
      this.favLocal = -1;
    }
    if (this.optPlaying < 0) {
      return;
    }
    const want: boolean = this.optPlaying === 1;
    if (this.playing === want || Date.now() - this.optAt > 1200) {
      this.optPlaying = -1;
    }
  }

  /** 有没有正在挂着的曲目：标题为空 = 未在播放 */
  private hasTrack(): boolean {
    return this.title.length > 0;
  }

  /** 收藏态显示：有点击乐观态就先认它，否则认 App 推下来的真实 fav */
  private showFav(): boolean {
    // 未在播放时不存在收藏态，红心一律回到白色空心（用户反馈：空卡还挂着红心）
    if (!this.hasTrack()) {
      return false;
    }
    if (this.favLocal >= 0) {
      return this.favLocal === 1;
    }
    return this.fav === 1;
  }

  /** 真实收藏态变了（App 内收藏 / 卡片点收藏后被 Web 回推）：乐观态交还权威值 */
  onFav(): void {
    this.favLocal = -1;
  }

  /**
   * 卡片是纯数据驱动：自身定时器/TextTimer 在真机上不会驱动重绘（实测无效），
   * 所以「App 已被杀」只能靠拿到的 dead 标记 / 心跳过期来判断，
   * 这两个值一到就由 provider 推一次新数据，卡片随之重绘。
   */
  private showPause(): boolean {
    if (this.dead === 1) {
      return false;
    }
    if (this.optPlaying >= 0) {
      return this.optPlaying === 1;
    }
    if (!this.playing) {
      return false;
    }
    return this.hb > 0 && Date.now() - this.hb < HEARTBEAT_ALIVE_MS;
  }

  /** 超过这个时间没收到心跳 = App 进程不在（被杀或已被冻结），公共事件没人收 */
  private alive(): boolean {
    return this.hb > 0 && Date.now() - this.hb < HEARTBEAT_ALIVE_MS;
  }

  /**
   * 卡片扩展进程确认「App 不在」时会回推 dead=1。
   * 这一次数据变化就是时钟：把刚才那次点击改成 router 拉起 App，用户只按了一下。
   */
  onDead(): void {
    if (this.dead !== 1 || this.tapMethod.length === 0) {
      return;
    }
    if (Date.now() - this.tapAt > 4000) {
      this.tapMethod = '';
      return;
    }
    const method: string = this.tapMethod;
    this.tapMethod = '';
    this.coldStart(method);
  }

  /**
   * 播控按钮的统一出口。
   *  App 在   → message：卡片事件回到 FormExtensionAbility 发公共事件，App 里静默执行，不打断界面。
   *  App 不在 → router：带参拉起 App 顺带把这次点击带过去（EntryAbility.handleCardActionWant 执行）。
   *            （卡片扩展进程自己 startAbility / WantAgent.trigger 会被系统拒绝：caller PERMISSION_DENIED；
   *              卡片里也不能用 setTimeout 补一次，编译期直接报 "setTimeout can't support form application"，
   *              所以「App 不在」的确认回推 dead=1 就成了唯一可用的补触发时钟，见 onDead）
   */
  private act(method: string): void {
    if (this.alive()) {
      this.tapMethod = method;
      this.tapAt = Date.now();
      postCardAction(this, { action: 'message', params: { method: method } });
    } else {
      this.tapMethod = '';
      this.coldStart(method);
    }
  }

  private coldStart(method: string): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: { melune_card_action: method }
    });
  }

  // ---------- 图标 ----------
  // 踩坑：ArkUI 的 Path 组件会把 commands 的坐标当 px 解释，而 width/height 是 vp，
  // 结果在 density=3 的真机上整个图形缩成 1/3（2×2 卡片实机已复现）。
  // 因此四个播控字形与主键有机圆块全部改成 SVG 资源，由 Image 统一按 vp 缩放。

  @Builder Heart(g: number) {
    // 踩坑 1：卡片里直接给 Image 挂 onClick 不生效（Image 在卡片组件子集里不是可点击组件），
    //          点击会穿透到根 Stack 的 onClick（= 打开播放页）。
    //          所以和播控三键一致：Stack 包 Image，onClick 挂在 Stack 上。
    // 踩坑 2：爱心只有 20vp 见方，紧贴右上角，手指落点稍偏就落到卡片空白处，
    //          空白处会继续往下穿到底下的播控行/整卡点击。热区因此放大到 g+14 见方，
    //          图标仍然贴在热区的右上角（TopEnd），视觉位置和之前完全一致。
    Stack({ alignContent: Alignment.TopEnd }) {
      Image(this.showFav() ? $r('app.media.ic_card_heart_on') : $r('app.media.ic_card_heart'))
        .width(g)
        .height(g * 0.93)
        .objectFit(ImageFit.Contain)
    }
    .width(g + 14)
    .height(g + 14)
    .onClick(() => {
      // 未在播放时没有可收藏的曲目：不发收藏命令、也不翻面，避免去切一个不存在的歌
      if (!this.hasTrack()) {
        return;
      }
      // 先本地翻面（立即视觉回执），再按统一出口发命令：
      // App 在 → message 公共事件静默切收藏；App 不在 → 带参拉起后补执行 toggleFavorite。
      // 点完 App 会经 setFavoriteState 把真值推回来，onFav 里再把乐观态交还。
      this.favLocal = this.showFav() ? 0 : 1;
      this.favAt = Date.now();
      this.act('favorite');
    })
  }

  // 上一首/下一首：按华为实测比例 63×52px = 21×17.3vp（竖条 12×48 + 圆角三角 48×52），
  // 参数 w 是墨迹宽度，高 = w × 0.8254
  @Builder BtnPrev(d: number, w: number) {
    Stack({ alignContent: Alignment.Center }) {
      Image($r('app.media.ic_card_prev'))
        .width(w)
        .height(w * 0.8254)
        .objectFit(ImageFit.Contain)
    }
    .width(d)
    .height(d)
    .scale({ x: this.scaleOf('prev'), y: this.scaleOf('prev') })
    .animation({ duration: 90, curve: Curve.Linear })
    .onClick(() => {
      this.act('prev');
    })
  }

  @Builder BtnPlay(d: number) {
    Stack({ alignContent: Alignment.Center }) {
      Image($r('app.media.ic_card_key'))
        .width(d)
        .height(d)
        .objectFit(ImageFit.Contain)
      if (this.showPause()) {
        Image($r('app.media.ic_card_pause'))
          .width(d)
          .height(d)
          .objectFit(ImageFit.Contain)
      } else {
        Image($r('app.media.ic_card_play'))
          .width(d)
          .height(d)
          .objectFit(ImageFit.Contain)
      }
    }
    .width(d)
    .height(d)
    .scale({ x: this.scaleOf('play'), y: this.scaleOf('play') })
    .animation({ duration: 90, curve: Curve.Linear })
    .onClick(() => {
      // 先本地翻转图标（手感秒响应），真实数据回来再校正；详见 onPulse
      this.optPlaying = this.showPause() ? 0 : 1;
      this.optAt = Date.now();
      this.act('playPause');
    })
  }

  @Builder BtnNext(d: number, w: number) {
    Stack({ alignContent: Alignment.Center }) {
      Image($r('app.media.ic_card_next'))
        .width(w)
        .height(w * 0.8254)
        .objectFit(ImageFit.Contain)
    }
    .width(d)
    .height(d)
    .scale({ x: this.scaleOf('next'), y: this.scaleOf('next') })
    .animation({ duration: 90, curve: Curve.Linear })
    .onClick(() => {
      this.act('next');
    })
  }

  @Builder Bar(h: number) {
    Stack({ alignContent: Alignment.Start }) {
      Row().width('100%').height(h).borderRadius(h / 2).backgroundColor(TRACK)
      Row()
        .width(`${this.progress}%`)
        .height(h)
        .borderRadius(h / 2)
        .backgroundColor(BAR_FILL)
    }
    .width('100%')
    .height(h)
  }

  // ---------- 沉浸式封面底 ----------
  // 必须是 Stack 的第一个子节点：formImages 交过来的临时图只有 Image 组件能取到，
  // 换成 backgroundImage / Stack.backgroundImage 在真机上永远是空白。
  @Builder Cover() {
    if (this.cover.length > 0) {
      Image(this.cover)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
        .interpolation(ImageInterpolation.High)
    } else {
      Column() {
        Text('♪')
          .fontSize(34)
          .fontColor('#FFFFFF')
          .opacity(0.16)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .linearGradient({ angle: 145, colors: [[this.tintTop, 0.0], [this.tintBot, 1.0]] })
    }
  }

  /** 压暗层：保证任何封面上文字与图标都读得清 */
  @Builder Scrim() {
    Column()
      .width('100%')
      .height('100%')
      .linearGradient({
        angle: 180,
        colors: [[SCRIM_CLEAR, 0.0], ['#00000026', 0.28], [SCRIM_MID, 0.55], [SCRIM_DEEP, 1.0]]
      })
  }

  /** 横向卡用的左右压暗：文字在左，右侧留出封面图案 */
  @Builder ScrimSide() {
    Column()
      .width('100%')
      .height('100%')
      .linearGradient({
        angle: 90,
        colors: [['#000000B8', 0.0], ['#00000066', 0.42], [SCRIM_CLEAR, 0.82]]
      })
  }

  private titleStr(): string {
    return this.title.length > 0 ? this.title : '未在播放';
  }

  private artistStr(): string {
    if (this.artist.length > 0) {
      return this.artist;
    }
    return '';
  }

  private curStr(): string {
    const parts: string[] = this.timeText.split('/');
    if (parts.length > 1) {
      return parts[0].trim();
    }
    return this.timeText.length > 0 ? this.timeText : '0:00';
  }

  private totStr(): string {
    const parts: string[] = this.timeText.split('/');
    if (parts.length > 1) {
      return parts[1].trim();
    }
    return '';
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      // 1) 封面铺满
      this.Cover()

      // 2) 压暗
      this.Scrim()

      // 3) 内容
      if (this.dimension === 1) {
        // 1*2（约 96×41vp）：最窄的一档，只留「封面 + 歌名 + 主键」
        Row() {
          Column() {
            Text(this.titleStr())
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(TEXT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            if (this.artistStr().length > 0) {
              Text(this.artistStr())
                .fontSize(9)
                .fontColor(SUB)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .margin({ top: 1 })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .justifyContent(FlexAlign.Center)
          .layoutWeight(1)

          this.BtnPlay(28)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 10, right: 8, bottom: 6 })
      } else if (this.dimension === 2) {
        // 2*2：封面满卡，歌名/艺人压在底部左侧，三键居中一行，收藏在右上角
        Column() {
          Row() {
            Blank()
            this.Heart(20)
          }
          .width('100%')
          .padding({ right: 3 })
          .margin({ top: 9 })

          Blank()

          Text(this.titleStr())
            .fontSize(15)
            .lineHeight(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          if (this.artistStr().length > 0) {
            Text(this.artistStr())
              .fontSize(11)
              .lineHeight(13)
              .fontColor(SUB)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 1 })
          }

          Row({ space: 8 }) {
            this.BtnPrev(30, 19)
            this.BtnPlay(40)
            this.BtnNext(30, 19)
          }
          .width('100%')
          .height(40)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .margin({ top: 8 })
        }
        .width('100%')
        .height('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 13, right: 13, bottom: 10 })
      } else if (this.dimension === 3) {
        // 2*4：横向卡，左侧文字 + 右侧三键；再补一层左深右浅的横向压暗
        this.ScrimSide()
        Row() {
          Column() {
            Row() {
              Column() {
                Text(this.titleStr())
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(TEXT)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                if (this.artistStr().length > 0) {
                  Text(this.artistStr())
                    .fontSize(11)
                    .fontColor(SUB)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                    .margin({ top: 2 })
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              this.Heart(20)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)

            if (this.showPause()) {
              this.Bar(2)
              Row() {
                Text(this.curStr()).fontSize(9).fontColor(SUB)
                Blank()
                Text(this.totStr()).fontSize(9).fontColor(SUB)
              }
              .width('100%')
              .margin({ top: 3 })
            }
          }
          .height('100%')
          .alignItems(HorizontalAlign.Start)
          .justifyContent(FlexAlign.Center)
          .layoutWeight(1)

          Row({ space: 14 }) {
            this.BtnPrev(30, 19)
            this.BtnPlay(41)
            this.BtnNext(30, 19)
          }
          .alignItems(VerticalAlign.Center)
          .margin({ left: 8 })
        }
        .width('100%')
        .height('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 15, right: 15, top: 12, bottom: 12 })
      } else {
        // 4*4：大卡。收藏在右上角，底部依次是歌名、艺人、当前歌词、进度、三键
        Column() {
          Row() {
            Blank()
            this.Heart(22)
          }
          .width('100%')

          Blank()

          Text(this.titleStr())
            .fontSize(19)
            .fontWeight(FontWeight.Medium)
            .fontColor(TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text(this.artistStr().length > 0 ? this.artistStr() : '弥音 · MELUNE')
            .fontSize(12)
            .fontColor(SUB)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 3 })
          Text(this.lyric.length > 0 ? this.lyric : ' ')
            .fontSize(12)
            .fontColor(LYRIC)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 7 })

          this.Bar(3)
          Row() {
            Text(this.curStr()).fontSize(10).fontColor(SUB)
            Blank()
            Text(this.totStr()).fontSize(10).fontColor(SUB)
          }
          .width('100%')
          .margin({ top: 5 })

          Row({ space: 26 }) {
            this.BtnPrev(38, 25)
            this.BtnPlay(54)
            this.BtnNext(38, 25)
          }
          .width('100%')
          .height(54)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .margin({ top: 12 })
        }
        .width('100%')
        .height('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 18, right: 18, top: 14, bottom: 14 })
      }
    }
    .width('100%')
    .height('100%')
    .borderRadius(CARD_RADIUS)
    .clip(true)
    .backgroundColor('#15151A')
    .onClick(() => {
      postCardAction(this, {
        action: 'router',
        abilityName: 'EntryAbility',
        params: { melune_open: 'nowplaying' }
      });
    })
  }
}
