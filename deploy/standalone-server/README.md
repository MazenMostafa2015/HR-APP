# Standalone ELMS Server Installer

This build creates one `SLL-Consult-ELMS-Server-Setup.exe` for the **server only**. It contains the Node.js API/web server, the built ELMS web client, a local MariaDB database, database migrations, and the Windows service wrapper. It does not package or modify the Electron desktop client. Existing desktop installations continue to connect to the server URL entered in the client. The product-specific filename is intentional: NSIS security guidance warns that a generic `setup.exe` filename can trigger Windows compatibility-shim DLL injection.

The target is 64-bit Windows 10 or later. Install with administrator rights. The installer registers automatic Windows services for the local database and Node server, applies database migrations, seeds only the basic Engineering/Operations departments and leave types, and opens the application port on Domain/Private Windows Firewall profiles for the local subnet. It does not create demo user accounts or leave requests.

After installation, edit `C:\ProgramData\SLL-Consult\ELMS\.env`. Set `MANUS_PROJECT_ID`, `MANUS_OAUTH_API_URL`, `MANUS_OAUTH_PORTAL_URL`, and `OWNER_OPEN_ID` to the approved Manus OAuth broker values and the initial administrator's exact identity. The installer generates the database password and `MANUS_JWT_SECRET`; do not replace either with a weak value. The authentication broker is external and its credentials are intentionally not embedded in the installer. SMTP and AI API values are optional, depending on which features the organization uses.

Keep `COOKIE_SECURE=true` and place the server behind an HTTPS reverse proxy before employees sign in. Use the organization’s approved DNS name and TLS certificate. The Node application listens on port 3000; MariaDB listens on port 3307 bound only to `127.0.0.1`. Do not expose the database port to the LAN or public Internet. The current Electron app should be configured with the HTTPS URL, not the local database port.

The Windows services are named `SLLConsultELMSDatabase` and `SLLConsultELMSServer`. Their logs, configuration, local attachments, and persistent database are stored under `C:\ProgramData\SLL-Consult\ELMS`. The uninstaller removes the services and firewall rule but deliberately preserves that data directory. Back it up together with `.env` before an upgrade or uninstall. Reinstalling the same version uses the existing data and applies forward migrations; it does not reset tables.

The installer is unsigned because no code-signing certificate was supplied. Windows SmartScreen may show an unknown-publisher warning. Sign the executable before broad organizational rollout.

## Build

Run `node deploy/standalone-server/build-setup.mjs` from the repository root after installing the locked project dependencies. The builder downloads the official Node.js and MariaDB Windows x64 archives, verifies their published SHA-256 checksums, bundles the server and migration code, and invokes NSIS. It requires Python 3, NSIS 3, and enough temporary disk space for the matching MariaDB source archive, which is included for GPL source availability. The output is `release/SLL-Consult-ELMS-Server-Setup.exe`.
