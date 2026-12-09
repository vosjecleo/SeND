// Run against tool/serve_web.py. All remote requests are intercepted; no real
// credentials, account creation, or third-party network traffic are involved.
import assert from 'node:assert/strict';
const {default: puppeteer} = await import(process.env.PUPPETEER_MODULE || 'puppeteer-core');
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_EXECUTABLE || '/usr/bin/chromium',
  headless: true, args: ['--no-sandbox'],
});
try {
  const page = await browser.newPage();
  // DOM state checks must not depend on animation frames. Headless CI can
  // throttle RAF while Flutter's platform-view/semantics layers are replaced;
  // the form has already switched by the time a RAF-based wait times out.
  const waitForDOM = predicate => page.waitForFunction(predicate, {polling: 100});
  await page.setViewport({width: 1920, height: 940});
  const logins = [];
  let registrations = 0;
  let hostedRegistrations = 0;
  let inviteRegistrationEnabled = false;
  let leaked = false;
  let formReady = false;
  const startupErrors = [], failedResources = [];
  page.on('pageerror', error => {
    if (!formReady && startupErrors.length < 10) startupErrors.push(error.message.slice(0, 300));
  });
  page.on('requestfailed', request => {
    if (!formReady && failedResources.length < 10) {
      failedResources.push({path: new URL(request.url()).pathname.slice(0, 200),
        error: request.failure()?.errorText?.slice(0, 200)});
    }
  });
  await page.setRequestInterception(true);
  page.on('request', req => {
    const url = new URL(req.url());
    if (url.origin === 'http://127.0.0.1:8139') {
      if (req.method() === 'POST') leaked = true;
      return req.continue();
    }
    const headers = {'access-control-allow-origin': '*',
      'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET,POST,OPTIONS'};
    const respond = (status, body) => req.respond({status, headers,
      contentType: 'application/json', body: JSON.stringify(body)});
    if (req.method() === 'OPTIONS') return respond(204, {});
    if (url.pathname === '/api/send/identity/v1/policy') {
      return respond(200, {
        api_version: 1, homeserver: 'https://matrix.deltie.net',
        server_name: 'deltie.net', minimum_age: 18,
        yivi_sources: inviteRegistrationEnabled ? ['brp'] : [],
        features: {yivi_registration: inviteRegistrationEnabled,
          invite_registration: inviteRegistrationEnabled},
      });
    }
    if (url.pathname.startsWith('/api/send/identity/v1/registrations')) {
      hostedRegistrations++;
      return respond(400, {errcode: 'M_INVITE_UNAVAILABLE', error: 'Synthetic rejection'});
    }
    if (url.pathname.endsWith('/versions')) return respond(200, {versions: ['v1.11']});
    if (url.pathname.endsWith('/login') && req.method() === 'GET') {
      return respond(200, {flows: [{type: 'm.login.password'}]});
    }
    if (url.pathname.endsWith('/login') && req.method() === 'POST') {
      logins.push(JSON.parse(req.postData()));
      return respond(403, {errcode: 'M_FORBIDDEN', error: 'Synthetic rejection'});
    }
    if (url.pathname.endsWith('/register')) registrations++;
    return respond(404, {});
  });
  await page.goto('http://127.0.0.1:8139/');
  try {
    await page.waitForSelector('#deltiecord-password', {visible: true, timeout: 60000});
  } catch (error) {
    await page.screenshot({path: 'web-autofill-failure.png'});
    console.error('Autofill startup failure', {startupErrors, failedResources});
    throw error;
  }
  formReady = true;
  const attributes = await page.$eval('#deltiecord-login', form => ({
    method: form.method,
    user: form.querySelector('[name=username]').autocomplete,
    password: form.querySelector('[name=password]').autocomplete,
    type: form.querySelector('[name=password]').type,
    labelled: [...form.querySelectorAll('input')].every(n => n.labels.length === 1),
  }));
  assert.deepEqual(attributes, {method: 'post', user: 'username',
    password: 'current-password', type: 'password', labelled: true});
  const formFits = () => waitForDOM(() => {
    const root = document.querySelector('#deltiecord-login')?.parentElement;
    const host = root?.parentElement;
    return host && getComputedStyle(host).overflowY !== 'auto' &&
      Math.abs(host.clientHeight - root.getBoundingClientRect().height) <= 1;
  });
  await formFits();
  await page.click('details > summary');
  await waitForDOM(() => document.querySelector('#deltiecord-homeserver').closest('details').open);
  await formFits();
  await page.click('details > summary');
  await formFits();
  const fill = (values) => page.evaluate(values => {
    for (const [id, value] of Object.entries(values)) {
      document.getElementById(`deltiecord-${id}`).value = value;
    }
  }, values);
  // Deliberately no input/change events: manager extensions may omit them.
  await fill({username: 'synthetic-autofill', password: 'not-a-real-password'});
  await page.click('#deltiecord-login button[type=submit]');
  for (let n = 0; n < 100 && !logins.length; n++) await new Promise(r => setTimeout(r, 100));
  assert.equal(logins[0]?.identifier?.user, 'synthetic-autofill');
  assert.equal(logins[0]?.password, 'not-a-real-password');
  await waitForDOM(() => !document.querySelector('#deltiecord-login button[type=submit]').disabled);
  await page.$eval('flt-semantics-placeholder', node => node.click());
  const signupButton = () => page.waitForSelector('::-p-text(Create an account on Deltie)');
  const toggle = await signupButton();
  // Enabling Flutter semantics can relayout the platform-view form. Wait for
  // the semantic button geometry to settle before generating a pointer event.
  await new Promise(resolve => setTimeout(resolve, 500));
  await toggle.click();
  const disabled = '::-p-text(Hosted signup is currently unavailable.)';
  const closeSignup = async () => {
    await (await page.waitForSelector('::-p-text(Back to sign in)')).click();
    await page.waitForSelector('::-p-text(Create a Deltie account)', {hidden: true});
  };
  await page.waitForSelector(disabled);
  await closeSignup();
  inviteRegistrationEnabled = true;
  await page.setViewport({width: 390, height: 720});
  await (await signupButton()).click();
  await page.waitForSelector('::-p-text(Verify with Yivi to register.)');
  await (await page.waitForSelector('::-p-text(Invitation)')).click();
  await page.waitForSelector('::-p-text(Use the single-use invitation code you received.)');
  assert.equal(await page.evaluate(() => Boolean(document.querySelector('[aria-modal=true]'))), false);
  await (await page.waitForSelector('::-p-text(Create account)')).click();
  await page.waitForSelector('::-p-text(Choose a username.)');
  await closeSignup();
  assert.equal(registrations, 0);
  assert.equal(hostedRegistrations, 0);
  await waitForDOM(() => document.querySelector('#deltiecord-password')?.autocomplete === 'current-password');
  await page.setViewport({width: 390, height: 844});
  await waitForDOM(() => [...document.querySelectorAll('#deltiecord-login input')]
    .filter(n => !n.disabled).every(n => {
      const r = n.getBoundingClientRect(); return r.left >= 0 && r.right <= 390;
    }));
  assert.equal(leaked, false);
  console.log('PASS: browser autofill, Matrix handoff, hosted signup policy, mobile layout, and no native HTTP submission.');
} finally {
  await browser.close();
}
