import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

const PREF_NAME: string = 'melune_kv';

/**
 * EchoSystem 的 kvGet/kvSet/kvDelete/kvKeys 落盘实现。
 * 原版 Android 侧用的是 SharedPreferences/DataStore，这里换成鸿蒙 preferences。
 */
export class KvStore {
  private pref: preferences.Preferences | null = null;
  private context: common.UIAbilityContext | null = null;

  attach(context: common.UIAbilityContext): void {
    this.context = context;
  }

  private async getPref(): Promise<preferences.Preferences> {
    const cached = this.pref;
    if (cached !== null) {
      return cached;
    }
    const ctx = this.context;
    if (ctx === null) {
      throw new Error('KvStore not attached to a UIAbilityContext');
    }
    const pref: preferences.Preferences = await preferences.getPreferences(ctx, PREF_NAME);
    this.pref = pref;
    return pref;
  }

  async get(key: string): Promise<string | null> {
    const pref = await this.getPref();
    const value: preferences.ValueType = await pref.get(key, '');
    const text: string = value as string;
    return text.length === 0 ? null : text;
  }

  async set(key: string, value: string): Promise<void> {
    const pref = await this.getPref();
    await pref.put(key, value);
    await pref.flush();
  }

  async delete(key: string): Promise<void> {
    const pref = await this.getPref();
    await pref.delete(key);
    await pref.flush();
  }

  async keys(prefix: string): Promise<string[]> {
    const pref = await this.getPref();
    const all: Object = await pref.getAll();
    const allKeys: string[] = Object.keys(all);
    const matched: string[] = [];
    for (const key of allKeys) {
      if (prefix.length === 0 || key.startsWith(prefix)) {
        matched.push(key);
      }
    }
    return matched;
  }
}
