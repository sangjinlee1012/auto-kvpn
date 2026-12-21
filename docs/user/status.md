# Reading the status

What each part of the status panel and the status window shows, each state and message, and the buttons that act
on the connection. [Using Auto KVPN](usage.md) covers everyday use, and
[History, Activity and performance](status-details.md) the lower part of the panel.

![Status panel: a green shield and Connected, the renewal time and time left, "Only KAIST sites use the VPN", the SMS and Email choices, the buttons Renew Session… and Disconnect, then History with its counts and bar](images/status-connected-history.png)

The status has these parts, top to bottom:

| Part | Shows |
| --- | --- |
| **Status** | The state, such as **Connected**, and what happens next, such as the renewal time. |
| **Verification code** | Choose **SMS** or **Email (manual)** for the next sign-in or renewal. This choice is locked during sign-in. |
| **Action row** | The connection's buttons, described below. |
| **Setup** | Only when Setup has a problem that the status above does not already name: the problem and its fix. |
| **History** | Explained in [History, Activity and performance](status-details.md). |
| **Performance** and **Connection Details** | Closed until you open them. |
| **Footer** | **Settings…**, **Help**, **About** and the quit control. |

![Status panel: Connected, then a separate Setup group with a warning sign, "Setup · 1 problem: Notifications off" and the button Allow Notifications](images/status-connected-readiness-problem.png)

| Panel shield | State | Meaning |
| --- | --- | --- |
| Filled with a lock | Connected | The tunnel is configured and the latest KAIST DNS check through it succeeded. |
| Half filled | Connecting | Checking the path, signing in, waiting for an automatic code, starting or checking the tunnel. |
| Outlined lock | Renewing | The same steps while a renewal replaces the session, after KAIST ended it at expiry or after **Renew Session…**. The VPN is offline for about a minute. |
| Crossed out | Waiting | A path check failed or an automatic retry is scheduled. Waiting is enough. |
| Crossed out, amber | Waiting for the SMS code, Helper stopped, … | It may end by itself, and you can help: the panel says how. |
| Exclamation mark, red | Action required, Reinstall needed | Nothing moves without you. The panel offers the action. |
| Outline | Off | No connection is requested. While the helper confirms a stop, the headline says **Disconnecting…**. |

The panel shows the path to KAIST as **Network › Internet › KVPN server › Sign-in › Tunnel › KAIST**, with the observed links and the first one that is broken. Apple's separate connectivity check is supporting evidence, not proof that every internet service works.

| What the panel says | What to do | What happens next |
| --- | --- | --- |
| No network, unavailable server or tunnel recovery | Wait, or fix the named network problem. | Auto KVPN checks again. When a retry is scheduled, its countdown is shown. |
| Network sign-in or DNS settings needed | Use the offered network action. | The next path check detects recovery. No VPN code is requested before the path works. |
| Enter the verification code from KAIST (email selected) | Type or paste the six digits in the email code window and press **Return**. | Closing the window clears the field. **Enter Verification Code…** reopens it until the deadline. |
| Waiting for the SMS code from KAIST (pictured below) | Wait, or type the code from your iPhone with **Enter Verification Code…**. | Messages is read until the deadline shown, at most five minutes after the attempt started. The first code sent, read or typed, is used. |
| Waiting for the SMS code (after 20 s) | Type the code from your iPhone, or keep waiting. | Messages is still read until the deadline. A typed code that works although no text reached this Mac turns **SMS code delivery** in Setup red. |
| Messages permission or forwarding missing | Use the named settings action. You can type the current code while the attempt is open. The code dialog says until when, such as "Enter by 14:32:10". | Restored Messages access is detected without requesting another SMS. |
| No KVPN text reached this Mac, or no SMS code was received | Fix any named permission problem, then choose **Request New Code**. If the text is not on your iPhone either, KAIST did not send it or it has not arrived yet. Activity shows KAIST's reply to the request. | The code dialog closes. A new attempt requests a new code, which invalidates the earlier one. |
| KAIST did not accept the request for a verification code | Choose **Request New Code**, or check the KAIST VPN web page. | The sign-in ends at once instead of waiting for a code that will not come. |
| Another KVPN session is active | Choose **Replace Other Session** only if that session may be disconnected. Otherwise choose **Keep Other Session**. | The same verified sign-in continues. No second code is needed. |
| Session confirmation expired | Choose **Sign In Again** or **Stop Trying**. | A new sign-in may request another code, and asks again if KAIST still reports an active session. |
| Sign-in failed or was interrupted after a code request | Choose **Request New Code** when ready. | Automatic sign-in pauses so that codes are not requested again and again. **Request New Code** is available at once. |
| Account, installation or unexpected error | Follow the named action. For a repeated unexpected error, inspect **Settings → Activity → Recent Diagnostic Messages** and report it at [GitHub Issues](https://github.com/sangjinlee1012/auto-kvpn/issues). | Account errors pause automatic sign-in. Retry is available once the attempt ends. |

![Status panel: an amber crossed-out shield and Waiting for the SMS code, the deadline with time left, and the buttons Enter Verification Code… and Cancel Sign-in](images/status-waiting-for-sms-code.png)

**Replace Other Session** confirms the pending sign-in and may end a connection on another device. It uses the time left in the five-minute sign-in attempt, and the panel counts down to that deadline. If it expires, the other session stays active and **Sign In Again** starts a fresh sign-in. Disconnect, account changes, sleep, a network change or an app restart ends the pending confirmation.

While a code is awaited, saving the same account or choosing **Allow Keychain Access** leaves the attempt and its code dialog as they are, and no control requests another text.

There is no hourly sign-in quota. Network and tunnel recovery stay automatic, with retries at most 30 seconds apart. Once an SMS has been requested, a failed or interrupted sign-in pauses instead, and **Request New Code** starts a new attempt at once, which invalidates the earlier code. Elsewhere the same button is **Retry Now**. The pause lasts through network changes and sleep while the app runs. Connect, an account change or restarting the app also start a new attempt. KAIST can still reject or limit requests itself.

Click the shield to open the live status panel, or open the status window. In the menu bar, a green lock means Connected, a red X means Off and an orange exclamation mark means there is a problem. Open the shield to see whether Auto KVPN is retrying or needs your help. The panel still uses amber for optional help and red for required action. Choose **Settings → General → Status Icon → Monochrome** for the system appearance, which keeps the exclamation mark. **Settings → General → Appearance** makes the windows, the status panel and alerts **Light** or **Dark**, or follows macOS with **System**, the default. The menu bar shield always follows the menu bar, and the Dock badge stays white. Connection changes appear at once. Statistics refresh every five seconds, or 2, 10 or 30 under **Settings → General → Statistics refresh**, which changes only the display.

The connection's buttons sit below **Verification code**, in the same place in every state. The action for a problem comes first on the left, then **Enter Verification Code…**, **Retry Now**, **Renew Session…** or **Connect** when offered. The button that ends the request is at the right of that row, named by what ending costs:

| Button | When | What ending costs |
| --- | --- | --- |
| **Disconnect** | A session is held, or may be: connected, recovering, starting the tunnel, or waiting with a session | The session is logged out, and the next **Connect** signs in with a new verification code. |
| **Cancel Sign-in** | A verification code was requested and the sign-in has not finished | The requested code is wasted. |
| **Keep Other Session** | KAIST asks to replace another session of your account | Nothing more: the other session stays, and this sign-in ends. |
| **Stop Trying** | Nothing is held or requested yet: checking the network, waiting to retry, or paused | Nothing: Auto KVPN stops trying. |

Each sends the same request as `auto-kvpn disconnect`. After it, the headline says **Disconnecting…** until the helper confirms that the tunnel stopped, and **Connect** is offered at once. Buttons that do not fit continue on a second line.

When the next renewal needs Keychain access, as after a reinstall, the panel says so in amber under the renewal time, such as "The renewal at 07:11 needs Keychain access.", and the row offers **Allow Keychain Access…**, which shows the macOS dialog at once while the panel stays open. Setup's group does not repeat it. When Setup has several other problems, its button is **Open Setup**. Choose **Renew Session…** to start a fresh session early. The confirmation explains the interruption before you choose **Cancel** or **Renew Session**, and the panel stays open through it, so the renewal's progress shows where you confirmed it. **Activity…** beside History opens saved connection activity. **About** names the installed version and source commit.
