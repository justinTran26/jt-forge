---
description: FastAPI conventions
globs: backend/**/*.py
alwaysApply: false
---

- Type every function. Validate input with Pydantic models.
- Give each route a response_model. Do not return a database object directly.
- Set an explicit status_code on each route (for example 201 for create). Raise HTTPException for errors.
- Use dependency injection (Depends) for the database session, settings, and the current user. Do not use global state.
- Read settings from environment variables. Never hard-code a secret.
- List the allowed CORS origins one by one. Do not use "*" with credentials.
- Add rate limits to login and other public write routes.
- Add a test for each new route.
