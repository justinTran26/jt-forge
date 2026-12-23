---
description: Use when the task touches auth, secrets, network calls, file upload, or user data
alwaysApply: false
---

- Treat all input as untrusted. Validate at the boundary.
- Never log tokens, passwords, or personal data.
- Do not disable TLS checks. Do not add broad CORS rules.
