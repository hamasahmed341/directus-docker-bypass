# Directus 11.17.4: IP Allowlisting in Docker (Local to Production)

**Applies to:** `directus/directus:11.17.4`, Docker Compose (default network only, no custom networks), MySQL, Redis Stack
**Last updated:** 6 December 2026

---

## 1. Overview

Directus 11 lets you restrict a **policy** to specific IP addresses (Settings → Access Policies → *IP Access*). When a request comes from an IP that is not in the list, Directus drops that policy from the user's permissions. If it was the user's only policy, the result is:

- **API:** `403 FORBIDDEN`
- **Data Studio:** "No App Access" screen

**Key takeaways**

1. Directus checks the IP **it actually sees**. Inside Docker this is usually not your Wi-Fi/LAN IP, so always measure it instead of guessing.
2. In Directus 11.x, `IP_TRUST_PROXY` defaults to `true`. Unless you change it, anyone can bypass the allowlist with a fake `X-Forwarded-For` header.
3. Administrator access is also a policy. It is unrestricted only because the default Administrator policy has no IP Access set. **Never add IPs to the Administrator policy**, or you can lock yourself out.
4. Local (Docker Desktop) testing only proves the mechanism works. Real IP filtering happens in production on a Linux server.

---

## 2. Corrections to the Previous Guide

| # | Previous guide said | Correction |
|---|---|---|
| 1 | Add `172.0.0.0/8` to the allowlist | Wrong and unsafe. Docker's private range is `172.16.0.0/12`; `172.0.0.0/8` also includes public internet IPs. On Docker Desktop, **all** traffic reaches the container from one internal IP, so allowing it effectively allows everyone. |
| 2 | No mention of header spoofing | `IP_TRUST_PROXY` defaults to `true` in 11.x (changed to `false` only in v12). Set it explicitly: `false` locally, `uniquelocal` behind Nginx in production. |
| 3 | "Administrators retain access regardless of IP settings" | Only true while the Administrator policy has no IP Access configured. |
| 4 | Gateway is "typically 172.17.x or 172.28.x" | Compose creates its own `<folder>_default` network with a varying subnet. On Mac/Windows, Directus usually sees Docker Desktop's forwarder IP, not that gateway. Measure via the activity log. |
| 5 | Step 1 says "comma-separated" but shows one value; inconsistent with Test B | Fixed values used throughout this guide. |
| 6 | "Three containers" with a one-row table; host IP shown as both `192.168.1.***` and `192.168.18.159` | Corrected below. |
| 7 | Production: "just replace with public IPs" | Behind a reverse proxy every request looks like it comes from the proxy. Needs `IP_TRUST_PROXY` plus a correct Nginx header. |
| 8 | Compose file | Typo `extensionsn`; obsolete `version:` key; unpinned `mysql:latest`; unused `mysql_data` named volume; DB and Redis ports open to all; Redis not connected to Directus; secrets inline; `depends_on` does not wait for MySQL readiness. |
| 9 | Secrets written in the document | Treat all values in this guide as **local only**. Generate new KEY, SECRET and passwords for production. |

---

## 3. Which IP Does Directus See?

| Environment | Request path | IP Directus sees |
|---|---|---|
| **macOS** (Docker Desktop) | Browser → `localhost:8089` → Docker Desktop port forwarder → Linux VM → container | Docker Desktop forwarder IP (observed: `192.168.22.1`) |
| **Windows** (Docker Desktop / WSL2) | Same pattern as Mac | A Docker Desktop internal IP (often `192.168.65.x` or `172.x.x.1`) |
| **Mac/Windows, other LAN device** | Device → `<host-LAN-IP>:8089` | **Same** internal IP as above (real IP is hidden) |
| **Linux production** (Nginx in front, configured as in Section 8) | Client → Nginx → `127.0.0.1:8089` → container | Client's real **public IP** |

**Why the compose gateway (e.g. `172.19.0.1`) did not work on Mac:** that gateway lives inside Docker Desktop's Linux VM. Traffic from macOS never originates there. Docker Desktop's port forwarder opens a new connection from its own interface (`192.168.22.1`), and that is the source IP Directus sees.

**Why the Wi-Fi IP (e.g. `192.168.18.159`) never works:** it is only your address on the home/office router. Docker replaces it before the request reaches Directus.

---

## 4. Local Setup

### 4.1 Folder structure
```
directus-docker/
├── docker-compose.yml
├── .env              # add to .gitignore
├── mysql_data/
├── uploads/
└── extensions/
```

### 4.2 `.env`
```env
# Database
DB_DATABASE=directusdb
DB_ROOT_PASSWORD=change-me-local

# Directus
DIRECTUS_KEY=<uuid>
DIRECTUS_SECRET=<uuid>
ADMIN_EMAIL=admin@example.com
ADMIN_PASSWORD=change-me-local
PUBLIC_URL=http://localhost:8089

# No reverse proxy locally: never trust forwarded headers
IP_TRUST_PROXY=false
```
Notes:
- `ADMIN_EMAIL` / `ADMIN_PASSWORD` are only used when the database is first created.
- If `mysql_data/` already exists, changing `DB_ROOT_PASSWORD` here does **not** change MySQL's actual password.
- Generate values with `uuidgen` (Mac), `[guid]::NewGuid()` (PowerShell) or `openssl rand -hex 32`.

### 4.3 `docker-compose.yml`
```yaml
services:
  mysql:
    image: mysql:8.4   # see version warning below
    restart: unless-stopped
    volumes:
      - ./mysql_data:/var/lib/mysql
    ports:
      - "127.0.0.1:3390:3306"
    environment:
      MYSQL_DATABASE: ${DB_DATABASE}
      MYSQL_ROOT_PASSWORD: ${DB_ROOT_PASSWORD}
    healthcheck:
      test: ["CMD-SHELL", "mysqladmin ping -h 127.0.0.1 -uroot -p$$MYSQL_ROOT_PASSWORD"]
      interval: 10s
      timeout: 5s
      retries: 10

  directus:
    image: directus/directus:11.17.4
    restart: unless-stopped
    ports:
      - "8089:8055"
    volumes:
      - ./uploads:/directus/uploads
      - ./extensions:/directus/extensions
    depends_on:
      mysql:
        condition: service_healthy
      redis-stack:
        condition: service_started
    environment:
      DB_CLIENT: "mysql"
      DB_HOST: "mysql"
      DB_PORT: "3306"
      DB_DATABASE: ${DB_DATABASE}
      DB_USER: "root"
      DB_PASSWORD: ${DB_ROOT_PASSWORD}
      KEY: ${DIRECTUS_KEY}
      SECRET: ${DIRECTUS_SECRET}
      ADMIN_EMAIL: ${ADMIN_EMAIL}
      ADMIN_PASSWORD: ${ADMIN_PASSWORD}
      PUBLIC_URL: ${PUBLIC_URL}
      WEBSOCKETS_ENABLED: "true"
      IP_TRUST_PROXY: ${IP_TRUST_PROXY}
      CACHE_ENABLED: "true"
      CACHE_STORE: "redis"
      CACHE_AUTO_PURGE: "true"
      REDIS: "redis://redis-stack:6379"

  redis-stack:
    image: redis/redis-stack:latest   # pin an exact version for production
    restart: unless-stopped
    ports:
      - "127.0.0.1:6391:6379"
    volumes:
      - redis_data:/data

volumes:
  redis_data:
```

> ⚠️ **MySQL version:** if `mysql_data/` was created by `mysql:latest` (9.x), do **not** switch to 8.4, because MySQL does not support downgrades. Run `docker compose exec mysql mysql --version` and pin that exact version. For a fresh setup, use `mysql:8.4` (LTS).

### 4.4 Start
```bash
docker compose down
docker compose up -d
docker compose ps
docker compose logs -f directus
```
Open `http://localhost:8089` and log in as admin.

---

## 5. Configure Policy IP Access (Local)

### Step 1: Create an admin static token
User Directory → your admin user → **Token** → Generate → Save.

### Step 2: Measure the IP Directus sees
Log in or out once in the browser, then run:
```bash
curl "http://localhost:8089/activity?sort=-timestamp&limit=5&fields=action,ip,timestamp" \
  -H "Authorization: Bearer ADMIN_TOKEN"
```
The `ip` value is your local allowlist IP (Mac example: `192.168.22.1`).

> The `docker network inspect <folder>_default` gateway (e.g. `172.19.0.1`) is **not** the right value on Mac/Windows. Use the activity log.

### Step 3: Create the policy
Settings → **Access Policies** → Create:

| Field | Value |
|---|---|
| Name | `devs` |
| Admin Access | Off |
| App Access | On (only if Data Studio is needed) |
| IP Access | IP from Step 2, e.g. `192.168.22.1` |
| Permissions | Required collections only (e.g. `pages`: read) |

### Step 4: Create the role and user
1. Settings → **User Roles** → create `Developer` → attach the `devs` policy.
2. User Directory → new user → Role: `Developer` → generate a Token → Save.

---

## 6. Verification Tests

Run all three. Each one proves something different.

**Test A: allowed IP (access should work)**
```bash
curl "http://localhost:8089/items/pages" -H "Authorization: Bearer DEV_TOKEN"
```
Expected: `{"data":[...]}`

**Test B: blocked IP.** Temporarily set the policy's IP Access to `10.255.255.255`.
```bash
curl "http://localhost:8089/items/pages" -H "Authorization: Bearer DEV_TOKEN"
```
Expected: `FORBIDDEN`

**Test C: spoofing blocked.** Keep IP Access at `10.255.255.255`.
```bash
curl "http://localhost:8089/items/pages" \
  -H "Authorization: Bearer DEV_TOKEN" \
  -H "X-Forwarded-For: 10.255.255.255"
```
Expected: `FORBIDDEN`. If data is returned, `IP_TRUST_PROXY=false` did not apply. Run `docker compose up -d --force-recreate directus` and retest.

Restore the correct IP after testing.

> **Limitation:** on Docker Desktop every device on the LAN arrives with the same internal IP, so the local allowlist cannot tell devices apart. This is expected. Local testing only validates the configuration.

---

## 7. No Static IP: What to Use

| IP type | Example | Relevant for |
|---|---|---|
| LAN / Wi-Fi IP | `192.168.18.159` | Nothing here. It is router-internal and changes via DHCP. |
| Docker Desktop internal IP | `192.168.22.1` | Local testing only |
| Public IP (`curl ifconfig.me`) | `203.0.113.50` | Production, but dynamic on home/office Wi-Fi |

Dynamic public IPs change when the router restarts or the ISP reassigns them. Many Pakistani ISPs also use CGNAT, where one public IP is shared by many customers, so allowlisting it may also let in strangers.

**Options (recommended order)**
1. **VPN with fixed IPs (recommended):** put the server and team devices on Tailscale or WireGuard, and allowlist only their VPN IPs (Tailscale: `100.x.x.x`). This works from any Wi-Fi.
2. **Static IP from the ISP:** PTCL, Nayatel, StormFiber and others offer this for a fee.
3. **Temporary:** allowlist the current public IP and update it whenever it changes. Admin is unaffected, so you can always log in to fix it. Use for testing only.

---

## 8. Production Deployment (Linux Server)

On Linux, Docker runs natively: there is no VM and no forwarder IP. Nginx passes the real client IP and Directus reads it from the header.

### 8.1 Compose changes
```yaml
  directus:
    ports:
      - "127.0.0.1:8089:8055"   # only reachable by Nginx on this host
  mysql:
    # remove the ports section
  redis-stack:
    # remove the ports section
```
> Docker bypasses UFW. Binding to `127.0.0.1` is required; do not rely on the firewall alone.

Also for production:
- Pin exact image versions for MySQL and Redis.
- Create a dedicated MySQL user with rights only on `directusdb`, instead of using root.

### 8.2 Production `.env`
```env
PUBLIC_URL=https://cms.yourdomain.com
IP_TRUST_PROXY=uniquelocal
DIRECTUS_KEY=<new>
DIRECTUS_SECRET=<new>
DB_ROOT_PASSWORD=<new strong password>
ADMIN_PASSWORD=<new strong password>
```
`uniquelocal` trusts forwarded headers only from private addresses (Nginx → Docker gateway), never from internet clients.

### 8.3 Nginx
```nginx
server {
    server_name cms.yourdomain.com;

    location / {
        proxy_pass http://127.0.0.1:8089;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $remote_addr;   # overwrite, never append
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Upgrade $http_upgrade;          # websockets
        proxy_set_header Connection "upgrade";
    }
}
```
Enable HTTPS:
```bash
sudo certbot --nginx -d cms.yourdomain.com
```

### 8.4 Measure before restricting
Log in as admin on production, then run:
```bash
curl "https://cms.yourdomain.com/activity?sort=-timestamp&limit=3&fields=ip,timestamp" \
  -H "Authorization: Bearer ADMIN_TOKEN"
```
- `ip` = your public IP → configuration is correct.
- `ip` = `172.x.x.x` → `IP_TRUST_PROXY` or the Nginx header is wrong. **Do not set the allowlist until this is fixed.**

### 8.5 Production allowlist
`devs` policy → IP Access, for example:
```
203.0.113.50, 100.101.102.103
```
(office static IP and/or VPN IPs)

**Never include** `192.168.22.1`, any `172.x` address, `127.0.0.1` or Docker subnets in production.

### 8.6 Production tests
Repeat Tests A, B and C against `https://cms.yourdomain.com`:
- From an allowed network → data returned
- From mobile data (not allowed) → `FORBIDDEN`
- With a spoofed `X-Forwarded-For` header → `FORBIDDEN`

---

## 9. Checklist & Troubleshooting

### Production checklist
- [ ] Image versions pinned (Directus, MySQL, Redis)
- [ ] New KEY, SECRET and all passwords
- [ ] Dedicated MySQL user (not root)
- [ ] MySQL and Redis ports not exposed; Directus bound to `127.0.0.1`
- [ ] `IP_TRUST_PROXY=uniquelocal` and Nginx sets `X-Forwarded-For $remote_addr`
- [ ] Activity log shows real public IPs
- [ ] Administrator policy has an empty IP Access
- [ ] Tests A, B and C pass on production
- [ ] Regular backups of `mysql_data/` and `uploads/`

### Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Allowed user gets `FORBIDDEN` locally | Allowlisted the Wi-Fi IP or compose gateway | Use the IP from the activity log (Section 5, Step 2) |
| Spoofed header bypasses the allowlist | `IP_TRUST_PROXY` still `true` | Set `false` locally / `uniquelocal` in production; recreate the container |
| Production activity log shows `172.x` | Proxy trust or header misconfigured | Check `.env` and the Nginx `X-Forwarded-For` line |
| Admin locked out | IP Access set on the Administrator policy | Clear `ip_access` for that policy directly in the `directus_policies` table |
| Policy change not taking effect | Cached permissions | `docker compose restart directus` |

### Scope note
Policy IP Access only protects the data that policy grants. The login page and any public-policy data are still reachable by everyone. To restrict the whole CMS to the office/VPN, also add `allow`/`deny` rules in Nginx.