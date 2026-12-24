import type { LocalAudioTrackInfo } from '@/native/echoSystem';

export interface LocalArtistMergeRule {
  source: string;
  target: string;
}

export interface TrackOrderPosition {
  disc: number;
  trackNo: number;
}

const FILENAME_TRACK_PREFIX_RE = /^(?:(\d{1,2})\s*[-_.]\s*)?(\d{1,3})\s*[.\-_、\s]\s*(?=\S)/;
const COLLAB_SPLIT_RE = /\s*(?:&|\/|、|,|，|\||;|\b(?:feat|ft)\.?(?=\s|$)|\bwith\b|\bx\b)\s*/i;

/**
 * Extracts (disc, trackNo) for original album track ordering (#92).
 * Prefers embedded/MediaStore metadata; falls back to leading numeric filename prefix (e.g. "02 - Song.flac" or "1-04 Song.mp3").
 */
export function extractTrackOrder(
  track: Pick<LocalAudioTrackInfo, 'trackNumber' | 'discNumber' | 'fileName' | 'title'>,
): TrackOrderPosition {
  const rawDisc = Number(track.discNumber || 0);
  const rawTrack = Number(track.trackNumber || 0);
  if (Number.isFinite(rawTrack) && rawTrack > 0) {
    const disc = Number.isFinite(rawDisc) && rawDisc > 0 ? Math.floor(rawDisc) : 1;
    return { disc, trackNo: Math.floor(rawTrack) };
  }
  const fileName = String(track.fileName || track.title || '').trim();
  const match = FILENAME_TRACK_PREFIX_RE.exec(fileName);
  if (match) {
    const disc = match[1] ? Math.max(1, parseInt(match[1], 10)) : 1;
    const trackNo = parseInt(match[2], 10);
    if (Number.isFinite(trackNo) && trackNo > 0 && trackNo <= 300) {
      return { disc, trackNo };
    }
  }
  return { disc: 99, trackNo: 9999 };
}

/**
 * Compares two local tracks by album name -> disc number -> track number -> filename/title (#92).
 */
export function compareTracksByAlbumOrder(
  a: Pick<LocalAudioTrackInfo, 'album' | 'trackNumber' | 'discNumber' | 'fileName' | 'title'>,
  b: Pick<LocalAudioTrackInfo, 'album' | 'trackNumber' | 'discNumber' | 'fileName' | 'title'>,
): number {
  const albumA = String(a.album || '').trim();
  const albumB = String(b.album || '').trim();
  if (albumA !== albumB) {
    const ac = albumA.localeCompare(albumB, 'zh-Hans-CN', { numeric: true });
    if (ac !== 0) return ac;
  }
  const posA = extractTrackOrder(a);
  const posB = extractTrackOrder(b);
  if (posA.disc !== posB.disc) return posA.disc - posB.disc;
  if (posA.trackNo !== posB.trackNo) return posA.trackNo - posB.trackNo;
  return String(a.fileName || a.title || '').localeCompare(String(b.fileName || b.title || ''), 'zh-Hans-CN', {
    numeric: true,
  });
}

/**
 * Splits a collaborative artist credit such as "陈奕迅 & 露云娜" or "Jay Chou / Lara" into clean member names (#93).
 */
export function splitCollabArtistNames(rawArtist: string): string[] {
  const clean = String(rawArtist || '').trim();
  if (!clean) return [];
  const parts = clean
    .split(COLLAB_SPLIT_RE)
    .map((p) => p.trim())
    .filter((p) => p.length > 0);
  return parts.length ? Array.from(new Set(parts)) : [clean];
}

/**
 * Resolves the target grouped artist name given user merge rules and optional auto-merge for collaborations (#93).
 */
export function resolveGroupedArtistName(
  rawArtist: string,
  mergeRules: readonly LocalArtistMergeRule[] = [],
  autoMergeCollab = false,
): { groupName: string; members: string[] } {
  const trimmed = String(rawArtist || '').trim();
  if (!trimmed) return { groupName: '', members: [] };
  const members = splitCollabArtistNames(trimmed);
  const lowerTrimmed = trimmed.toLowerCase();

  for (const rule of mergeRules) {
    const src = String(rule.source || '').trim().toLowerCase();
    const dst = String(rule.target || '').trim();
    if (!src || !dst) continue;
    if (lowerTrimmed === src) {
      return { groupName: dst, members };
    }
  }
  if (autoMergeCollab && members.length > 1) {
    const primary = members[0];
    // Also honor custom rule targeting primary artist
    const primaryLower = primary.toLowerCase();
    for (const rule of mergeRules) {
      if (String(rule.source || '').trim().toLowerCase() === primaryLower && rule.target.trim()) {
        return { groupName: rule.target.trim(), members };
      }
    }
    return { groupName: primary, members };
  }
  return { groupName: trimmed, members };
}

export interface LocalArtistAlbumBucket {
  album: string;
  count: number;
  coverUrl: string;
  tracks: LocalAudioTrackInfo[];
}

/**
 * Builds per-album buckets for an artist with tracks pre-sorted in original album order (#92 & #94).
 */
export function buildArtistAlbumBuckets(
  artistTracks: readonly LocalAudioTrackInfo[],
  unknownAlbumLabel = '未知专辑',
): LocalArtistAlbumBucket[] {
  const map = new Map<string, LocalArtistAlbumBucket>();
  for (const tr of artistTracks) {
    const alb = String(tr.album || '').trim() || unknownAlbumLabel;
    let bucket = map.get(alb);
    if (!bucket) {
      bucket = { album: alb, count: 0, coverUrl: '', tracks: [] };
      map.set(alb, bucket);
    }
    bucket.count += 1;
    bucket.tracks.push(tr);
    if (!bucket.coverUrl) {
      bucket.coverUrl = tr.coverDataUrl || tr.coverUrl || '';
    }
  }
  const out = Array.from(map.values());
  for (const b of out) {
    b.tracks.sort(compareTracksByAlbumOrder);
  }
  out.sort((a, b) => b.count - a.count || a.album.localeCompare(b.album, 'zh-Hans-CN'));
  return out;
}
