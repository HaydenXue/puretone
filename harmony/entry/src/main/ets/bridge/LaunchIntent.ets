/**
 * 拉起意图（跨 Ability 与页面的一次性标记）。
 *
 * 冷启动时 EntryAbility.onCreate 比 Index 页面早得多，eventHub 事件会在页面注册监听前发出而丢失，
 * 所以这里留一个静态标记，等 Web 真挂上 mediaCommand 监听了再取（见 BridgeDispatcher 的 addListener 钩子）。
 */
export class LaunchIntent {
  private static openNowPlaying: boolean = false;
  private static cardCommand: string = '';
  private static cardCommandAt: number = 0;

  /** 卡片命令的有效期：超过这个时间还没被取走就作废，避免下次启动误执行旧命令 */
  private static readonly CARD_COMMAND_TTL_MS: number = 20000;

  static requestOpenNowPlaying(): void {
    LaunchIntent.openNowPlaying = true;
  }

  static consumeOpenNowPlaying(): boolean {
    const pending: boolean = LaunchIntent.openNowPlaying;
    LaunchIntent.openNowPlaying = false;
    return pending;
  }

  /**
   * 桌面卡片按钮把「App 没在运行时的那一次点击」存下来。
   *
   * 卡片进程发不了 mediaCommand，只能带参拉起 EntryAbility；
   * 冷启动时 Web 还没挂好 onMediaCommand 监听，所以先存着，
   * 等前端调用 EchoPlayer.addListener('mediaCommand') 时再补推（BridgeDispatcher.flushCardCommand）。
   */
  static requestCardCommand(command: string): void {
    LaunchIntent.cardCommand = command;
    LaunchIntent.cardCommandAt = Date.now();
  }

  static consumeCardCommand(): string {
    if (LaunchIntent.cardCommand.length === 0) {
      return '';
    }
    const age: number = Date.now() - LaunchIntent.cardCommandAt;
    const pending: string = LaunchIntent.cardCommand;
    LaunchIntent.cardCommand = '';
    LaunchIntent.cardCommandAt = 0;
    if (age > LaunchIntent.CARD_COMMAND_TTL_MS) {
      return '';
    }
    return pending;
  }
}
