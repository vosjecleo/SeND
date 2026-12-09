"""Memory-only bounded mail queue for verified mailbox recovery."""
import smtplib
import ssl
from collections import deque
from contextlib import contextmanager
from email.message import EmailMessage
from email.utils import formatdate, make_msgid
from urllib.parse import urlsplit


class RecoveryMail:
    def __init__(self, store, worker, *, smtp_host, sender, recovery_url,
                 smtp_port=None, smtp_security='implicit_tls', username=None,
                 password=None):
        parsed = urlsplit(recovery_url)
        if (parsed.scheme != 'https' or parsed.netloc != 'deltie.net' or
                not parsed.path.startswith('/') or parsed.query or parsed.fragment):
            raise ValueError('Configure a fixed hosted recovery page')
        if smtp_security not in ('implicit_tls', 'starttls'):
            raise ValueError('Configure encrypted SMTP transport')
        if (username is not None or password is not None) and (not username or not password):
            raise ValueError('SMTP authentication requires both username and token')
        self.store, self.worker = store, worker
        self.host, self.sender, self.security = smtp_host, sender, smtp_security
        self.port = smtp_port if smtp_port is not None else (
            587 if smtp_security == 'starttls' else 465)
        self.url = recovery_url
        self.username, self.password = username, password
        self._queue = deque()

    def enqueue(self, address):
        if len(self._queue) < 64:
            self._queue.append((address, self.store.now()))

    async def deliver_one(self):
        if not self._queue:
            return
        address, time_queued = self._queue.popleft()
        if self.store.now() - time_queued > 60:
            return
        try:
            result = await self.store.prepare_recovery(address)
            if result is not None:
                await self.worker(self._send, *result)
        except Exception:
            # Do not log SMTP replies, which can include addresses or content.
            # The public handler has already returned the same 202.
            return

    @contextmanager
    def _connection(self):
        context = ssl.create_default_context()
        starttls = self.security == 'starttls'
        connection = (smtplib.SMTP(self.host, self.port, timeout=8) if starttls else
                      smtplib.SMTP_SSL(self.host, self.port, timeout=8, context=context))
        with connection as client:
            if starttls:
                # Abort if TLS cannot be negotiated. Never authenticate or
                # send a message on the cleartext connection.
                client.starttls(context=context)
            if self.username is not None:
                client.login(self.username, self.password)
            yield client

    def _send(self, recipient, token):
        mail = EmailMessage()
        mail['From'] = self.sender
        mail['To'] = recipient
        mail['Subject'] = 'Reset your Deltie Matrix password'
        mail['Date'] = formatdate(usegmt=True)
        mail['Message-ID'] = make_msgid(domain='deltie.net')
        mail.set_content(
            'This link expires after 15 minutes. If you did not request a reset, ignore it.\n\n'
            + self.url + '#' + token +
            '\n\nResetting a password does not restore encrypted chat history or recovery keys.\n')
        with self._connection() as client:
            client.send_message(mail)
