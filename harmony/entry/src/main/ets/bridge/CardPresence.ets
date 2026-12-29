/**
 * 「桌面卡片还在不在」+「当前是不是在播」这两个状态，决定主应用里所有心跳类定时器该跑多快。
 *
 * 之前是不管有没有卡片、不管是否播放，都按固定 2s 往闪存里写心跳、按 2.5s 往卡片推一次数据。
 * 对一台息屏挂在后台听歌的手机来说，这是持续的唤醒源：CPU 醒了、闪存也擦了，歌却根本没变。
 * 现在：没有卡片 → 一次都不写；暂停 → 降到 8s 一次；播放中 → 保持原来的 2s/2.5s。
 */
export class CardPresence {
  private static cardCount: number = 0;
  private static playing: boolean = false;

  static setCards(count: number): void {
    CardPresence.cardCount = count;
  }

  static hasCards(): boolean {
    return CardPresence.cardCount > 0;
  }

  static setPlaying(playing: boolean): void {
    CardPresence.playing = playing;
  }

  static isPlaying(): boolean {
    return CardPresence.playing;
  }
}
