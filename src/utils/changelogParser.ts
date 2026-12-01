/**
 * Extracts release notes for a specific version heading (e.g. `2.7.0-beta.4` or `v2.7.0-beta.4`)
 * from `CHANGELOG.md`, returning the markdown body up to the next `## ` section.
 */
export function extractVersionChangelog(markdown: string, version: string): string {
  const source = String(markdown || '').replace(/\r\n/g, '\n').trim();
  if (!source) return '';

  const normalized = version.trim().replace(/^v/i, '');
  const escaped = normalized.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const lines = source.split('\n');
  const exactRe = normalized
    ? new RegExp(`^##\\s+v?${escaped}(?:\\s|$|\\()`)
    : /^##\s+/;

  let startIdx = lines.findIndex((line) => exactRe.test(line.trim()));
  if (startIdx === -1) {
    startIdx = lines.findIndex((line) => /^##\s+/.test(line.trim()));
  }
  if (startIdx === -1) return source;

  let endIdx = lines.length;
  for (let i = startIdx + 1; i < lines.length; i += 1) {
    if (/^##\s+/.test(lines[i].trim())) {
      endIdx = i;
      break;
    }
  }

  return lines.slice(startIdx + 1, endIdx).join('\n').trim();
}
