import fs from 'node:fs';
import path from 'node:path';

const REPO = process.env.GITHUB_REPOSITORY || 'HaydenXue/puretone';
const README_PATH = path.resolve(process.cwd(), 'README.md');
const START_MARKER = '<!-- CONTRIBUTORS:START -->';
const END_MARKER = '<!-- CONTRIBUTORS:END -->';
const COLUMNS = 7;

function escapeHtml(value) {
  return String(value || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

async function fetchContributors() {
  const headers = {
    Accept: 'application/vnd.github+json',
    'User-Agent': 'melune-contributors-sync',
  };
  if (process.env.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
  }

  const res = await fetch(`https://api.github.com/repos/${REPO}/contributors?per_page=100`, {
    headers,
  });
  if (!res.ok) {
    throw new Error(`GitHub contributors API failed: HTTP ${res.status}`);
  }
  const list = await res.json();
  if (!Array.isArray(list)) {
    throw new Error('Unexpected GitHub contributors API response');
  }

  return list.filter(
    (item) =>
      item &&
      item.type === 'User' &&
      typeof item.login === 'string' &&
      !item.login.endsWith('[bot]') &&
      Number(item.contributions) > 0,
  );
}

function renderContributorsHtml(contributors) {
  const rows = [];
  for (let i = 0; i < contributors.length; i += COLUMNS) {
    const slice = contributors.slice(i, i + COLUMNS);
    const cells = slice
      .map((user) => {
        const login = escapeHtml(user.login);
        const profileUrl = `https://github.com/${encodeURIComponent(user.login)}`;
        const avatarUrl = `https://avatars.githubusercontent.com/u/${Number(user.id)}?v=4&s=128`;
        const commits = Number(user.contributions) || 0;
        const unit = commits === 1 ? 'commit' : 'commits';
        return [
          '    <td align="center" valign="top" width="118">',
          `      <a href="${profileUrl}">`,
          `        <img src="${avatarUrl}" width="60" height="60" alt="@${login}" /><br />`,
          `        <sub><b>@${login}</b></sub>`,
          '      </a><br />',
          `      <sub>${commits} ${unit}</sub>`,
          '    </td>',
        ].join('\n');
      })
      .join('\n');
    rows.push(`  <tr>\n${cells}\n  </tr>`);
  }

  return [
    START_MARKER,
    '<table>',
    ...rows,
    '</table>',
    END_MARKER,
  ].join('\n');
}

async function main() {
  const readme = fs.readFileSync(README_PATH, 'utf8');
  const startIdx = readme.indexOf(START_MARKER);
  const endIdx = readme.indexOf(END_MARKER);
  if (startIdx === -1 || endIdx === -1 || endIdx <= startIdx) {
    throw new Error(`Missing ${START_MARKER} ... ${END_MARKER} markers in README.md`);
  }

  const contributors = await fetchContributors();
  if (contributors.length === 0) {
    throw new Error('No contributors returned from GitHub API');
  }

  const rendered = renderContributorsHtml(contributors);
  const nextReadme =
    readme.slice(0, startIdx) + rendered + readme.slice(endIdx + END_MARKER.length);

  if (nextReadme !== readme) {
    fs.writeFileSync(README_PATH, nextReadme, 'utf8');
    console.log(`Updated README.md with ${contributors.length} contributor(s): ${contributors.map((c) => c.login).join(', ')}`);
  } else {
    console.log(`README.md contributors wall already up to date (${contributors.length} contributor(s)).`);
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
