import smtplib
import ssl
import unittest
from unittest.mock import patch

from identity_mail import RecoveryMail


class RecoveryMailTests(unittest.TestCase):
    def mailer(self, **options):
        return RecoveryMail(
            None, None, smtp_host='relay.example.org', sender='recovery@example.org',
            recovery_url='https://deltie.net/send-recovery/', **options)

    def test_starttls_precedes_authentication_and_delivery(self):
        with patch('identity_mail.smtplib.SMTP') as smtp:
            client = smtp.return_value.__enter__.return_value
            self.mailer(
                smtp_security='starttls', username='recovery@example.org',
                password='fixture-token',
            )._send('recipient@example.org', 'fixture-link')
            smtp.assert_called_once_with('relay.example.org', 587, timeout=8)
            self.assertEqual(
                [call[0] for call in client.method_calls],
                ['starttls', 'login', 'send_message'])
            context = client.starttls.call_args.kwargs['context']
            self.assertTrue(context.check_hostname)
            self.assertEqual(context.verify_mode, ssl.CERT_REQUIRED)
            message = client.send_message.call_args.args[0]
            self.assertRegex(message['Message-ID'], r'^<[^>]+@deltie\.net>$')
            self.assertIsNotNone(message['Date'])
            self.assertIn('https://deltie.net/send-recovery/#fixture-link',
                          message.get_content())

    def test_starttls_failure_never_falls_back_to_cleartext(self):
        with patch('identity_mail.smtplib.SMTP') as smtp:
            client = smtp.return_value.__enter__.return_value
            client.starttls.side_effect = smtplib.SMTPNotSupportedError()
            with self.assertRaises(smtplib.SMTPNotSupportedError):
                self.mailer(
                    smtp_security='starttls', username='recovery@example.org',
                    password='fixture-token',
                )._send('recipient@example.org', 'fixture-link')
            client.login.assert_not_called()
            client.send_message.assert_not_called()

    def test_existing_implicit_tls_default_remains_encrypted(self):
        with patch('identity_mail.smtplib.SMTP_SSL') as smtp:
            client = smtp.return_value.__enter__.return_value
            self.mailer()._send('recipient@example.org', 'fixture-link')
            self.assertEqual(smtp.call_args.args, ('relay.example.org', 465))
            self.assertTrue(smtp.call_args.kwargs['context'].check_hostname)
            client.starttls.assert_not_called()
            client.send_message.assert_called_once()
