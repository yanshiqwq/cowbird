// 登录流程按需加载 Playwright。
const fs = require('fs');
const path = require('path');
const cfg = require('./config');

let _pw = null;

function pw() {
  if (_pw) return _pw;
  const tries = [
    // 显式指定：容器/服务器上常把 playwright-core 装在镜像里某个固定路径，
    // 既不在项目 node_modules 也不在 NODE_PATH，只能靠环境变量告诉它。
    () => {
      if (!process.env.COWBIRD_PW_MODULE) throw new Error('（未设置 COWBIRD_PW_MODULE）');
      return require(process.env.COWBIRD_PW_MODULE);
    },
    () => require('playwright-core'),
    () => require(path.join(cfg.HOME, 'node_modules', 'playwright-core')),
  ];
  const errs = [];
  for (const t of tries) {
    try { _pw = t(); return _pw; } catch (e) { errs.push(e.message.split('\n')[0]); }
  }
  throw new Error(
    '找不到 playwright-core。装一份（npm i playwright-core），或用 COWBIRD_PW_MODULE 指向已有的副本\n  ' +
    errs.join('\n  ')
  );
}

function hasPlaywright() {
  try { pw(); return true; } catch { return false; }
}

// 「装了 playwright-core」≠「能起浏览器」：包里只有驱动，浏览器是单独的东西。
// WSL 里最典型 —— 包能 require，但没装 Linux 版 chromium，一 launch 就 Executable doesn't exist。
// 返回可执行文件路径（找不到返回 null）。
function chromeBin() {
  const explicit = process.env.COWBIRD_BROWSER;
  if (explicit && fs.existsSync(explicit)) return explicit;
  const cands = process.platform === 'win32'
    ? ['C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
       'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
       'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
       'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe']
    : ['/usr/bin/chromium', '/usr/bin/chromium-browser', '/usr/bin/google-chrome',
       '/usr/bin/google-chrome-stable', '/usr/bin/microsoft-edge', '/usr/bin/microsoft-edge-stable'];
  for (const p of cands) {
    try { if (fs.existsSync(p)) return p; } catch {}
  }
  return null;
}

// 起浏览器的方式：优先用找到的可执行文件；找不到时 Win/mac 还能靠 channel 让 playwright
// 走注册表/标准安装位置，找不到时返回 null。
function launchOpts() {
  const exe = chromeBin();
  if (exe) return { executablePath: exe };
  if (process.env.COWBIRD_BROWSER) return { channel: process.env.COWBIRD_BROWSER };
  if (process.platform === 'win32' || process.platform === 'darwin') return { channel: 'msedge' };
  return null;
}

// 给人看的一句话（doctor 用）
function describe() {
  const exe = chromeBin();
  if (exe) return exe;
  const o = launchOpts();
  return o && o.channel ? `channel:${o.channel}（按注册表解析）` : null;
}

/**
 * 一次性的干净上下文（用完就关）：拿 cookie 这种一次性动作都用它。
 * 不碰持久 profile，所以能跑在服务器/容器里。
 * userAgent 由调用方给 —— 有的平台把登录态跟 UA 绑在一起，换 UA 等于换账号。
 */
async function launchEphemeral({ headless = true, userAgent } = {}) {
  const how = launchOpts();
  if (!how) {
    const e = new Error(
      '起不了浏览器：这台机器上没有 Edge/chromium（可用 COWBIRD_BROWSER 指定路径）。\n' +
      (process.platform === 'linux' ? '  WSL 里通常没有 Linux 版浏览器 —— 这类命令在 Windows/macOS 侧执行即可。' : '')
    );
    e.code = 'E_NO_BROWSER';
    throw e;
  }
  const browser = await pw().chromium.launch({
    ...how,
    headless,
    args: ['--no-first-run', '--no-default-browser-check', '--no-sandbox', '--disable-dev-shm-usage'],
  });
  try {
    const ctx = await browser.newContext({ userAgent, viewport: { width: 1100, height: 720 } });
    return { browser, ctx };
  } catch (error) {
    try { await browser.close(); } catch { /* 保留创建上下文时的异常 */ }
    throw error;
  }
}

module.exports = { pw, hasPlaywright, chromeBin, launchOpts, describe, launchEphemeral };
