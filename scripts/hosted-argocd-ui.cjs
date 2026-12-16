const { chromium } = require('/tmp/pr15-ui/node_modules/playwright-core');

(async () => {
  const browser = await chromium.launch({executablePath: '/usr/bin/google-chrome', args: ['--no-sandbox']});
  const page = await browser.newPage({viewport: {width: 1440, height: 1000}, ignoreHTTPSErrors: true, colorScheme: 'light'});
  try {
    await page.goto('http://127.0.0.1:8080/');
    await page.getByText('version=1.1.0').waitFor();
    await page.screenshot({path: 'evidence/screenshots/10-http-v110.png'});
    await page.goto('https://127.0.0.1:8081/login');
    await page.locator('input[placeholder="Username"], input[name="username"], input:not([type])').first().fill('admin');
    await page.locator('input[type=password]').first().fill(process.env.ARGO_LAB_PASSWORD);
    await page.getByRole('button', {name: /sign in|login|log in/i}).click();
    await page.waitForURL(url => !url.pathname.endsWith('/login'));
    await page.goto('https://127.0.0.1:8081/applications/argocd/demo-web');
    await page.getByText('Healthy', {exact: false}).first().waitFor();
    await page.getByText('Synced', {exact: false}).first().waitFor();
    await page.screenshot({path: 'evidence/screenshots/09-argocd-healthy.png', fullPage: true});
  } finally {
    await browser.close();
  }
})().catch(error => {console.error(error.message);process.exit(1);});
