# Security

## Reporting

Use GitHub's private vulnerability reporting ("Report a vulnerability" under this repository's Security tab). If that is unavailable, open an issue without exploit details and a maintainer will follow up.

## Scope

Sarathi Pulse and its reference billing writer (`scripts/pulse_billing.py`). Report problems in Hermes Agent itself to that project.

Of particular interest:

- the app launching or running something it should not (the restart action, the Hermes and Logs buttons)
- the app writing outside its own files, reading message text, or making a network connection
- the writer leaking a token or credential label into any file it writes
