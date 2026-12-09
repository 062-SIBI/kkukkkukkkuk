/* 강아지 그림 기준(앱 쪽): index.html의 진짜 kcSvg로 looks.json의 생김새를 자세 5가지 x 밝고 어두운 바탕으로 PNG(4배, 투명 바탕)로 찍는다.
   run.sh(DogDraw.swift)가 찍은 것과 나란히 놓고 본다. 밖으로 보내는 것은 없다(내 컴퓨터의 서버에서 index.html만 연다).
   쓰는 법: 저장소 맨 위에서 python -m http.server 8765 를 켜 두고
            NODE_PATH="$(npm root -g)" node ios-kit/dogcheck/ref.js http://127.0.0.1:8765/index.html ref_out */
const { chromium } = require('playwright');
const fs = require('fs'), path = require('path');
const url = process.argv[2] || 'http://127.0.0.1:8765/index.html';
const out = process.argv[3] || 'ref_out';
const looks = JSON.parse(fs.readFileSync(path.join(__dirname, 'looks.json'), 'utf8'));
const poses = ['stand', 'sniff', 'walk', 'sit', 'lie'];

(async () => {
  fs.mkdirSync(out, { recursive: true });
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 400, height: 300 }, deviceScaleFactor: 4 });
  await page.goto(url);
  await page.waitForFunction(() => window.__kk && window.__kk.kc && window.__kk.kc.svg, null, { timeout: 30000 });
  await page.evaluate(() => {
    const st = document.createElement('style');
    st.textContent = 'html,body{background:transparent!important} body>*:not(#dogref){visibility:hidden!important}' +
      '#dogref{position:fixed;left:0;top:0;width:190px;height:116px;z-index:2147483647;visibility:visible;background:transparent}' +
      '#dogref svg{display:block;width:190px;height:116px}';
    document.head.appendChild(st);
    const h = document.createElement('div'); h.id = 'dogref'; document.body.appendChild(h);
  });
  let n = 0;
  for (const [name, look] of Object.entries(looks)) {
    for (const pose of poses) {
      for (const dark of [false, true]) {
        await page.evaluate(([l, p, d]) => { document.getElementById('dogref').innerHTML = window.__kk.kc.svg(l, p, false, d); }, [look, pose, dark]);
        await page.locator('#dogref').screenshot({ path: path.join(out, `${name}_${pose}_${dark ? 'dark' : 'light'}.png`), omitBackground: true, animations: 'disabled' });
        n++;
      }
    }
  }
  await browser.close();
  console.log(`찍은 그림 ${n}장 -> ${out}`);
})().catch(e => { console.error(e); process.exit(1); });
