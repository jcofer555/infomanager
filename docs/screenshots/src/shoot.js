const { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch();
  const p = await b.newPage({ deviceScaleFactor: 2, viewport: { width: 1100, height: 900 } });
  await p.goto('file://' + __dirname + '/mockups.html');
  const ids = process.argv.slice(2);
  for (const id of ids) { await p.locator('#s_' + id).screenshot({ path: __dirname + '/../example_' + id + '.png' }); }
  await b.close();
})();
