'use strict';
(() => {
  let token = location.hash.slice(1);
  history.replaceState(null, '', location.pathname);
  const form = document.querySelector('form');
  const status = document.querySelector('#status');
  const [password, confirm] = form.querySelectorAll('input');
  const button = form.querySelector('button');
  let retryKey;
  if (!/^[A-Za-z0-9_-]{43}$/.test(token)) {
    token = '';
    status.textContent = 'Open the full reset link from your recovery email.';
    return;
  }
  status.textContent = '';
  form.hidden = false;
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (button.disabled || !token) return;
    if (!password.value || password.value !== confirm.value) {
      status.textContent = 'Enter matching passwords.';
      return;
    }
    retryKey ??= crypto.randomUUID();
    button.disabled = true;
    password.readOnly = confirm.readOnly = true;
    status.textContent = 'Resetting password…';
    try {
      const response = await fetch('/api/send/identity/v1/recovery/email/complete', {
        method: 'POST',
        redirect: 'error',
        credentials: 'omit',
        cache: 'no-store',
        referrerPolicy: 'no-referrer',
        headers: {'Content-Type': 'application/json', 'Idempotency-Key': retryKey},
        body: JSON.stringify({recovery_token: token, new_password: password.value}),
      });
      const result = await response.json();
      if (response.status === 200 && result.status === 'password_reset') {
        status.textContent = 'Password reset. You can now sign in with your new password.';
        token = password.value = confirm.value = '';
        form.hidden = true;
      } else if (response.status === 202) {
        status.textContent = 'The reset is pending. Wait a moment, then retry this attempt.';
        button.textContent = 'Retry';
      } else if (result.errcode === 'M_WEAK_PASSWORD') {
        status.textContent = 'Choose a stronger password.';
        password.readOnly = confirm.readOnly = false;
        retryKey = undefined;
      } else if (result.errcode === 'M_RECOVERY_UNAVAILABLE') {
        status.textContent = 'This reset link is unavailable. Request another link in SeND.';
        form.hidden = true;
        token = password.value = confirm.value = '';
      } else {
        status.textContent = 'Could not confirm the reset. Wait a moment, then retry this attempt.';
        button.textContent = 'Retry';
      }
    } catch (_) {
      status.textContent = 'Could not confirm the reset. Check your connection and retry.';
      button.textContent = 'Retry';
    } finally {
      button.disabled = false;
    }
  });
})();
