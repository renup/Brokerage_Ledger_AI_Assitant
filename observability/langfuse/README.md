# Langfuse (local trace viewer)

Start: `docker compose up -d` in this folder, then open http://localhost:3000.
Stop: `docker compose stop` (traces are kept). `docker compose down -v` deletes them.

Passwords are in `.env` here, which is never committed. This setup is for one laptop:
no backups and no high availability.
