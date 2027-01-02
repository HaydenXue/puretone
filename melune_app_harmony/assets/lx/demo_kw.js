/* 示例音源：酷我直连（真实取址演示 / 自建音源模板）
 *
 * 这是一条标准洛雪（LX）兼容音源：只声明 musicUrl 能力，取址分两步
 *   1) 拿到酷我 rid：音源本身就是酷我来的歌，直接用 meta.hash；其它平台的歌按
 *      「歌名 + 歌手」在酷我搜一遍换源（这正是社区音源常见的换源做法）
 *   2) 用酷我官方 mobi 接口把 rid 换成真实播放直链
 * 不依赖任何第三方聚合服务器，所以不会像公共聚合 API 那样一挂就全挂。
 */
const { EVENT_NAMES, request, on, send } = globalThis.lx

const KW_SEARCH =
  'https://search.kuwo.cn/r.s?ft=music&itemset=web_2013&client=kt&pn=0&rn=8&rformat=json&encoding=utf8&all='
const KW_MOBI =
  'https://mobi.kuwo.cn/mobi.s?f=web&source=kwplayer_ar_5.1.0.0_B_jiakong_vh.apk&type=convert_url_with_sign&br='

const BR = {
  '128k': '128kmp3',
  '192k': '192kmp3',
  '320k': '320kmp3',
  'flac': '2000kflac',
  'flac24bit': '2000kflac',
  'hires': '2000kflac',
}

const httpGet = (url) =>
  new Promise((resolve, reject) => {
    request(url, { timeout: 20000 }, (err, resp) => {
      if (err) return reject(err)
      resolve(resp)
    })
  })

// 酷我搜索返回的是单引号伪 JSON，JSON.parse 会直接炸，这里做一次宽松解析
const looseJson = (text) => {
  // 宿主若已经给了解析好的对象，直接用
  if (text && typeof text === 'object' && !(text instanceof String)) return text
  const t = String(text || '').trim()
  try {
    return JSON.parse(t)
  } catch (e) {}
  try {
    return JSON.parse(t.replace(/'/g, '"'))
  } catch (e) {
    return null
  }
}

const norm = (s) =>
  String(s || '')
    .replace(/&nbsp;/gi, ' ')
    .replace(/<[^>]+>/g, '')
    .replace(/\s+/g, '')
    .toLowerCase()

const pick = (list, name, singer) => {
  const n = norm(name)
  const a = norm(singer)
  let best = null
  let bestScore = -1
  for (const it of list) {
    const sn = norm(it.SONGNAME)
    const sa = norm(it.ARTIST)
    let score = 0
    if (sn === n) score += 6
    else if (sn.indexOf(n) >= 0 || n.indexOf(sn) >= 0) score += 3
    if (a && sa === a) score += 4
    else if (a && (sa.indexOf(a) >= 0 || a.indexOf(sa) >= 0)) score += 2
    if (score > bestScore) {
      bestScore = score
      best = it
    }
  }
  return bestScore > 0 ? best : list[0] || null
}

const ridBySearch = async (name, singer) => {
  // 先只搜歌名：酷我把「歌名 歌手」整体当关键词时会跑偏，只搜歌名再用歌手打分最准
  let resp = await httpGet(KW_SEARCH + encodeURIComponent(name || ''))
  let data = looseJson(resp.body)
  let list = (data && data.abslist) || []
  if (!list.length) {
    resp = await httpGet(KW_SEARCH + encodeURIComponent(`${name} ${singer}`.trim()))
    data = looseJson(resp.body)
    list = (data && data.abslist) || []
  }
  const hit = pick(list, name, singer)
  if (!hit) throw new Error('酷我搜索无结果')
  return String(hit.DC_TARGETID || hit.MUSICRID || '').replace(/^MUSIC_/, '')
}

const urlByRid = async (rid, quality) => {
  const br = BR[quality] || '128kmp3'
  const resp = await httpGet(KW_MOBI + br + '&rid=' + rid)
  const data = looseJson(resp.body)
  const url = data && data.data && data.data.url
  if (!url) throw new Error((data && (data.msg || data.code)) ? `取址失败 ${data.msg || data.code}` : '取址失败')
  return { url: String(url), quality }
}

const musicUrl = async (source, info) => {
  const mi = (info && info.musicInfo) || {}
  const meta = mi.meta || {}
  const name = mi.name || meta.name || ''
  const singer = mi.singer || meta.singer || ''
  // 1) 本身就是酷我的歌：meta.hash 就是 rid
  const rawHash = mi.hash || meta.hash || ''
  if (/^\d+$/.test(String(rawHash))) {
    try {
      return await urlByRid(String(rawHash), info.type)
    } catch (e) {}
  }
  // 2) 其它平台换源：按歌名+歌手在酷我搜
  const rid = await ridBySearch(name, singer)
  return urlByRid(rid, info.type)
}

// ---- 歌词：按「歌名 + 歌手」查 LRCLIB，再退网易云（歌词本来就跨平台，跟音源平台无关） ----
const LRCLIB = 'https://lrclib.net/api/search?'
const NE_SEARCH =
  'https://music.163.com/api/search/get/web?csrf_token=&type=1&offset=0&limit=3&s='
const NE_LYRIC = 'https://music.163.com/api/song/lyric?id='
const NE_HEADERS = {
  'User-Agent':
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36',
  Referer: 'https://music.163.com/',
}

const plainToLrc = (text) =>
  String(text || '')
    .split(/\r?\n/)
    .filter((l) => l.trim())
    .map((l, i) => `[00:${String(Math.min(i * 4, 59)).padStart(2, '0')}.00]${l}`)
    .join('\n')

const lyricFromLrclib = async (name, singer) => {
  const q =
    `track_name=${encodeURIComponent(name)}` +
    (singer ? `&artist_name=${encodeURIComponent(singer)}` : '')
  const resp = await httpGet(LRCLIB + q)
  const list = looseJson(resp.body)
  const arr = Array.isArray(list) ? list : []
  const hit =
    arr.find((x) => x && x.syncedLyrics && x.syncedLyrics.trim()) ||
    arr.find((x) => x && x.plainLyrics && x.plainLyrics.trim())
  if (!hit) return ''
  return hit.syncedLyrics && hit.syncedLyrics.trim()
    ? hit.syncedLyrics
    : plainToLrc(hit.plainLyrics)
}

const lyricFromNetease = async (name, singer) => {
  const keyword = `${name} ${singer}`.trim()
  const resp = await httpGet(NE_SEARCH + encodeURIComponent(keyword), {
    headers: NE_HEADERS,
  })
  const data = looseJson(resp.body)
  const songs = (data && data.result && data.result.songs) || []
  for (const s of songs.slice(0, 2)) {
    if (!s || !s.id) continue
    const lr = await httpGet(NE_LYRIC + s.id + '&lv=1&kv=1&tv=-1', {
      headers: NE_HEADERS,
    })
    const ld = looseJson(lr.body)
    const text = ld && ld.lrc && ld.lrc.lyric
    if (text && String(text).trim()) return String(text)
  }
  return ''
}

const lyric = async (source, info) => {
  const mi = (info && info.musicInfo) || {}
  const name = mi.name || ''
  const singer = mi.singer || ''
  let text = ''
  try {
    text = await lyricFromLrclib(name, singer)
  } catch (e) {}
  if (!text) {
    try {
      text = await lyricFromNetease(name, singer)
    } catch (e) {}
  }
  if (!text) throw new Error('没有找到歌词')
  return { lyric: text, tlyric: '' }
}

on(EVENT_NAMES.request, ({ source, action, info }) => {
  switch (action) {
    case 'musicUrl':
      return musicUrl(source, info)
    case 'lyric':
      return lyric(source, info)
    default:
      return Promise.reject(new Error('不支持的 action: ' + action))
  }
})

send(EVENT_NAMES.inited, {
  status: true,
  openDevTools: false,
  sources: {
    kw: {
      name: '酷我音乐（直连）',
      type: 'music',
      actions: ['musicUrl', 'lyric'],
      qualitys: ['128k', '192k', '320k', 'flac'],
    },
    '*': {
      name: '洛雪歌词兜底',
      type: 'music',
      actions: ['lyric'],
      qualitys: [],
    },
  },
})
