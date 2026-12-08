# Sign-in worker

The Python program that performs one KAIST sign-in for the app: `auth_worker.py` runs the attempt and reports
each step as a JSON line, `kvpn_gateway.py` follows KAIST's web sign-in, and `kvpn_sms.py` reads the SMS code
from Messages. The build copies these files into the app, which starts the worker once per sign-in.

Start with [Sign-in](../docs/architecture.md#sign-in) in the architecture page, and with
[sign-in requirements](../docs/requirements/sign-in.md) for what it must do.
