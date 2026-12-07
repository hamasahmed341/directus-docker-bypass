
---

# Directus 11.17.4: Docker Setup & Policy IP Allowlisting Guide

**Version:** 2.0 (replaces "IP Allowlisting & Docker Subnet Testing Guide" v1)
**Date:** 4 December 2026
**Applies to:** `directus/directus:11.17.4`, MySQL 8.4, Redis Stack, Docker Desktop (Windows/WSL2) and Linux servers

---

## 1. Overviewc

This guide covers four things:

- Running Directus locally in Docker with a corrected compose setup.
- Restricting a custom policy (e.g. **Devs**) so that only specific IP addresses can use it.
- Working out which IP address to allowlist when your connection has no static IP.
- Moving the same setup to production safel
y.

### 1.1 How policy IP access works

- Each policy has its own **IP Access** list (`ip_access`). It accepts IPs, ranges and CIDR blocks.
- If the list is **empty**, the policy has no IP restriction.
- The model is **subtractive**. If the request IP is not on a policy's list, that whole policy is removed for that request. The user's other policies still apply.
- A user gets **HTTP 403 / "No App Access"** only when none of their remaining policies grant the access they need.

### 1.2 Key takeaways

> **Admins are not automatically exempt.** The Administrator policy has its own IP Access field. Admin access only stays unrestricted as long as no IP restriction is placed on the admin policy.

> **Directus decides by the IP it sees, not your machine's IP.** Inside Docker, the request reaches Directus through the Docker network gateway, so that gateway IP is what Directus sees.

> **`IP_TRUST_PROXY` must be set deliberately.** Its default is `true`, which means a client can send a fake `X-Forwarded-For` header and bypass the allowlist.

---

## 2. Environment

### 2.1 Containers

| Service | Image | Host port | Container port | Purpose |
|---|---|---|---|---|
| `mysql` | `mysql:8.4` | `127.0.0.1:3390` | 3306 | Database |
| `directus` | `directus/directus:11.17.4` | `127.0.0.1:8089` | 8055 | API + Data Studio |
| `redis-stack` | `redis/redis-stack:latest` | `127.0.0.1:6391` | 6379 | Cache / messaging |

All three run on a dedicated network `directus_net` with a fixed subnet `172.28.0.0/16` and gateway `172.28.0.1`.

### 2.2 Problems in the original compose file

| # | Problem | Impact | Fix |
|---|---|---|---|
| 1 | Volume path typo `/directus/extensionsn` | Extensions never load | `/directus/extensions` |
| 2 | `version: '3.8'` | Obsolete, causes a warning | Remove |
| 3 | `mysql:latest` | Unplanned major upgrades can break the DB | Pin `mysql:8.4` |
| 4 | `depends_on` without healthcheck | Directus may start before MySQL is ready and crash | Healthcheck + `condition: service_healthy` |
| 5 | Directus connects as `root` | Excessive DB privileges | Dedicated DB user |
| 6 | Ports bound to all interfaces | Anyone on the same WiFi can reach Directus, MySQL and Redis | Bind to `127.0.0.1` |
| 7 | `mysql_data` named volume declared but unused | Confusing config | Remove declaration |
| 8 | Redis not connected to Directus | Redis does nothing | Add `REDIS` env |
| 9 | Secrets in compose file | Leak risk via Git | Move to `.env` |
| 10 | No fixed network subnet | Gateway IP can change and break the allowlist | Fixed subnet `172.28.0.0/16` |
| 11 | `IP_TRUST_PROXY` not set (default `true`) | Allowlist bypass via spoofed `X-Forwarded-For` | Set `false` locally |

---

## 3. Local Setup Steps

### Step 1: Create the project folder

```
directus-project/
├── docker-compose.yml
├── .env
├── uploads/
├── extensions/
└── mysql_data/
```

Add `.env` and `mysql_data/` to `.gitignore`.

### Step 2: Create `.env`

```env
# Database
MYSQL_ROOT_PASSWORD=<strong-root-password>
DB_DATABASE=directusdb
DB_USER=directus
DB_PASSWORD=<strong-db-password>

# Directus
DIRECTUS_KEY=<random-uuid>
DIRECTUS_SECRET=<random-long-string>
ADMIN_EMAIL=<admin-email>
ADMIN_PASSWORD=<strong-admin-password>
PUBLIC_URL=http://localhost:8089
```

> **Note:** MySQL creates `DB_USER` only when the data folder is empty. If you reuse an existing `mysql_data` folder, either start with a fresh folder or temporarily set `DB_USER=root` and `DB_PASSWORD` to the root password.

### Step 3: Create `docker-compose.yml`

```yaml
name: directus-local

services:
  mysql:
    image: mysql:8.4
    restart: unless-stopped
    volumes:
      - ./mysql_data:/var/lib/mysql
    ports:
      - "127.0.0.1:3390:3306"
    environment:
      MYSQL_DATABASE: ${DB_DATABASE}
      MYSQL_USER: ${DB_USER}
      MYSQL_PASSWORD: ${DB_PASSWORD}
      MYSQL_ROOT_PASSWORD: ${MYSQL_ROOT_PASSWORD}
    healthcheck:
      test: ["CMD-SHELL", "mysqladmin ping -h 127.0.0.1 -uroot -p$$MYSQL_ROOT_PASSWORD --silent"]
      interval: 10s
      timeout: 5s
      retries: 10
      start_period: 30s
    networks:
      - directus_net

  directus:
    image: directus/directus:11.17.4
    restart: unless-stopped
    ports:
      - "127.0.0.1:8089:8055"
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
      DB_USER: ${DB_USER}
      DB_PASSWORD: ${DB_PASSWORD}
      KEY: ${DIRECTUS_KEY}
      SECRET: ${DIRECTUS_SECRET}
      ADMIN_EMAIL: ${ADMIN_EMAIL}
      ADMIN_PASSWORD: ${ADMIN_PASSWORD}
      PUBLIC_URL: ${PUBLIC_URL}
      WEBSOCKETS_ENABLED: "true"
      REDIS: "redis://redis-stack:6379"
      # No reverse proxy locally: never trust X-Forwarded-For
      IP_TRUST_PROXY: "false"
    networks:
      - directus_net

  redis-stack:
    image: redis/redis-stack:latest
    container_name: udp-redis-stack
    restart: unless-stopped
    ports:
      - "127.0.0.1:6391:6379"
    volumes:
      - redis_data:/data
    networks:
      - directus_net

networks:
  directus_net:
    ipam:
      config:
        - subnet: 172.28.0.0/16
          gateway: 172.28.0.1

volumes:
  redis_data:
```

> **LAN access:** If teammates must open Directus from other machines on the same WiFi, change `127.0.0.1:8089:8055` to `8089:8055`. Be aware that their requests will also appear to come from the gateway IP (see Section 5, item 6).

### Step 4: Start the stack

```bash
docker compose down
docker compose up -d
docker compose ps
docker compose logs -f directus
```

When the logs show `Server started at http://0.0.0.0:8055`, open `http://localhost:8089` and sign in as admin.

### Step 5: Find the IP that Directus actually sees

**5a. Check the network gateway:**

```bash
docker network inspect directus-local_directus_net --format "{{range .IPAM.Config}}{{.Gateway}}{{end}}"
```

The expected result is `172.28.0.1`.

**5b. Confirm from Directus itself.** Docker Desktop on Windows sometimes forwards traffic from its own internal address (for example `192.168.65.x`), so always confirm:

1. Leave the Devs policy **IP Access empty**.
2. Sign in once as a user who has the Devs policy.
3. Run:

```bash
docker compose exec mysql mysql -uroot -p -e "SELECT ip, action, timestamp FROM directusdb.directus_activity ORDER BY id DESC LIMIT 5;"
```

The IP on the `login` row is the IP to allowlist.

### Step 6: Configure the Devs policy

Go to **Settings → Access Policies → Devs**.

| Setting | Value |
|---|---|
| IP Access | `172.28.0.1` (or the IP found in Step 5b) |
| App Access | On (only if the user needs the Data Studio) |
| Admin Access | Off |
| Permissions | Required collections, e.g. `pages` → Read |
| Assigned to | Developer role or specific users |

Do **not** use `172.0.0.0/8` (see Section 5, item 2).

### Step 7: Create a static token

Open the developer user → **Token** field → generate → **Save**. Copy the token for testing.

---

## 4. Verification Tests

| Test | Policy IP Access | Request | Expected result |
|---|---|---|---|
| A: Allowed | `172.28.0.1` | Normal request | `{"data":[...]}` |
| B: Blocked | `10.10.10.10` | Normal request | `FORBIDDEN`; Data Studio shows "No App Access" |
| C: Spoof attempt | `10.10.10.10` | With `X-Forwarded-For: 172.28.0.1` | Still `FORBIDDEN` |

**Test A and B command:**

```bash
curl -X GET "http://localhost:8089/items/pages" -H "Authorization: Bearer <token>"
```

**Test C command:**

```bash
curl -X GET "http://localhost:8089/items/pages" -H "Authorization: Bearer <token>" -H "X-Forwarded-For: 172.28.0.1"
```

If Test C returns data, `IP_TRUST_PROXY` is not set correctly. Fix it before going further.

After testing, set the Devs policy IP Access back to `172.28.0.1`.

### 4.1 Lockout recovery

If a policy locks you out, clear its IP restriction directly in the database:

```bash
docker compose exec mysql mysql -uroot -p -e "UPDATE directusdb.directus_policies SET ip_access = NULL WHERE name = 'Devs';"
docker compose restart directus
```

Replace `'Devs'` with the name of the affected policy.

---

## 5. Corrections to the Previous Guide (v1)

| # | v1 statement | Problem | Correct approach |
|---|---|---|---|
| 1 | "Administrator accounts retain complete, unrestricted access regardless of IP allowlist settings." | Admin policy has its own `ip_access` field. Admins stayed unrestricted only because the restriction was on the Devs policy. | Treat the admin policy like any other. Plan a recovery path before restricting it. |
| 2 | Allowlist `172.0.0.0/8` | Only `172.16.0.0/12` is private. The rest of `172.0.0.0/8` is public internet address space. | Allow the exact gateway IP, e.g. `172.28.0.1`. |
| 3 | Bridge "typically in 172.17.0.0/16 or 172.28.0.0/16" | `172.17.0.0/16` is the default bridge. Compose creates its own network with a variable subnet. | Fix the subnet in the compose file. |
| 4 | Allowlist includes `127.0.0.1` and `192.168.18.159` | Neither address ever reaches Directus inside Docker. The WiFi IP also changes via DHCP. | Remove both for local use. |
| 5 | "Three interconnected Docker containers"; table lists one | Inconsistent | All three are documented in Section 2.1. |
| 6 | Test A uses `192.168.1.***`, elsewhere `192.168.18.159`; Test B uses three entries, Step 1 uses one | Inconsistent | Single consistent value throughout. |
| 7 | Allowing the gateway treated as security | Anyone who can reach the published port also appears as the gateway IP and passes the check. | Locally, real protection is binding the port to `127.0.0.1`. |
| 8 | `IP_TRUST_PROXY` not mentioned | Default `true` allows allowlist bypass via spoofed `X-Forwarded-For`. | `false` locally; proxy IP/range only in production. |
| 9 | "Policy dropped → immediate 403" | Other policies still apply after one is dropped. | 403 only happens when no remaining policy grants the access. |
| 10 | Production section only says "replace with static IPs" | Missing reverse proxy, HTTPS, header handling, IPv6, dynamic IP problem | See Sections 6 and 7. |

---

## 6. Which IP to Use Without a Static IP

### 6.1 The three IPs

| IP | What it is | Where it matters |
|---|---|---|
| `192.168.18.159` (example) | Private LAN IP assigned by your WiFi router | Nowhere in this setup |
| `172.28.0.1` | Docker network gateway | **Local allowlist** |
| Public IP (check with `curl ifconfig.me`) | IP assigned by your ISP, seen by the internet | **Production allowlist** |

### 6.2 The problem

- Your public IP is **dynamic**. It can change after a router restart or at the ISP's discretion, which will lock you out.
- Many ISPs use **CGNAT**, where the same public IP is shared by many customers. Allowlisting it would also allow those other customers.

**How to check for CGNAT:** open your router's admin page and note its WAN IP, then compare with `curl ifconfig.me`. If they differ, or the WAN IP starts with `100.64.`–`100.127.`, you are behind CGNAT.

### 6.3 Options

| Option | How it works | Recommended? |
|---|---|---|
| **VPN with a static exit IP** | Run WireGuard on a small VPS (or on the production server). Team members connect to the VPN. Allowlist only the VPN server's IP. Works from home, office or mobile data. | **Yes (best)** |
| **Static IP from ISP** | Paid add-on from most ISPs | Fine for a single fixed location |
| **Office static IP** | Use the office connection's fixed IP | Fine, combine with VPN for remote work |
| **Allowlist the ISP range** | Allow a whole block of the ISP's addresses | **No.** Lets thousands of unrelated users through |

---

## 7. Production Deployment Checklist

### 7.1 Architecture

```
Internet ──HTTPS──> Nginx / Caddy (reverse proxy) ──HTTP──> Directus (internal network only)
```

Directus must not be directly reachable from the internet.

### 7.2 Reverse proxy (Nginx example)

The proxy must **overwrite** the forwarded header, not append to it:

```nginx
location / {
    proxy_pass http://directus:8055;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
}
```

The `Upgrade` / `Connection` lines are needed because WebSockets are enabled.

### 7.3 Directus environment changes

```env
PUBLIC_URL=https://cms.yourdomain.com
IP_TRUST_PROXY=172.28.0.0/16
```

Set `IP_TRUST_PROXY` to the proxy's IP or network range only, never `true`.

**If Cloudflare is in front:**

```env
IP_CUSTOM_HEADER=CF-Connecting-IP
```

Only do this if the server firewall accepts traffic **only from Cloudflare's IP ranges**. Otherwise this header can also be spoofed.

### 7.4 Checklist

- [ ] Reverse proxy with HTTPS in front of Directus
- [ ] Directus port not published publicly
- [ ] MySQL and Redis ports not published publicly
- [ ] `IP_TRUST_PROXY` set to the proxy IP/range only
- [ ] Devs policy IP Access = VPN or office static IP only (e.g. `203.0.113.50`)
- [ ] IPv6 address added to allowlists if the domain has an AAAA record (or IPv6 disabled)
- [ ] Separate policy for frontend/backend services, with their server IPs allowlisted if restricted
- [ ] One break-glass admin account with 2FA enforced
- [ ] Recovery SQL (Section 4.1) tested and documented
- [ ] New `KEY`, `SECRET`, DB passwords and admin password generated (do not reuse local values)
- [ ] `ADMIN_EMAIL` / `ADMIN_PASSWORD` removed from env after first bootstrap
- [ ] Tests A, B and C repeated in production: from an allowed IP, from a non-allowed IP (e.g. mobile data), and with a spoofed header
- [ ] Database and uploads backups scheduled

---

## 8. References

- [Directus: Access Control](https://directus.com/docs/guides/auth/access-control)
- [Directus: Policies API](https://docs.directus.io/reference/system/policies)
- [Directus: Configuration Options](https://deploy-preview-13073--directus-docs.netlify.app/configuration/config-options)
- [Directus: IP resolution source (`get-ip-from-req`)](https://app.unpkg.com/@directus/api@33.3.1/files/dist/utils/get-ip-from-req.js)

---

Doc English mein rakha hai kyunki aap ka purana guide bhi English mein tha aur yeh team ya production mein share hoga. Agar Roman Urdu version chahiye to bata dein.