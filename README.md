# 🎵 Vinyl Collection Manager

A Progressive Web App to manage your personal vinyl record collection. Scan barcodes, search Discogs, track your collection, and explore artist discographies ranked by community ratings.

## Features

- **Barcode scanning** via device camera (ZXing library)
- **Discogs & MusicBrainz integration** for album metadata
- **Collection management** — add, browse, remove vinyls
- **Artist discography ranking** by weighted Discogs rating
- **PWA** — installable on mobile, works offline for collection browsing
- **Dark theme**, mobile-first responsive design

---

## Prerequisites

- Docker & Docker Compose
- A domain name pointed at your server
- A Discogs account (for API token)

---

## Getting a Discogs API Token

1. Create a free account at [discogs.com](https://www.discogs.com)
2. Go to **Settings → Developers** → [https://www.discogs.com/settings/developers](https://www.discogs.com/settings/developers)
3. Click **Generate new token**
4. Copy the token — you'll use it as `DISCOGS_TOKEN`

---

## Local Development Setup

### 1. Clone and configure

```bash
git clone <your-repo>
cd vinyl-collection
cp .env.example .env
```

Edit `.env`:

```env
DB_PASSWORD=a_strong_password_here
DISCOGS_TOKEN=your_discogs_token
API_KEY=generate_a_random_string_here   # e.g. openssl rand -hex 32
DOMAIN=localhost
```

### 2. Run the database migration

```bash
docker compose up postgres -d
docker compose exec postgres psql -U vinyl_user -d vinyl_collection \
  -f /docker-entrypoint-initdb.d/001_init.sql
```

Or connect manually and run `backend/src/db/migrations/001_init.sql`.

### 3. Start all services

```bash
docker compose up --build
```

The app will be available at `http://localhost` (via Nginx).

### 4. Set the frontend API key

Create `frontend/.env.local`:

```env
REACT_APP_API_URL=http://localhost/api
REACT_APP_API_KEY=your_api_key_from_env
```

---

## Production Deployment on DigitalOcean

### 1. Create a Droplet

- Ubuntu 22.04 LTS, minimum 1 GB RAM (2 GB recommended)
- Enable SSH key authentication

### 2. Install Docker

```bash
ssh root@your-server-ip

# Install Docker
curl -fsSL https://get.docker.com | sh
systemctl enable docker

# Install Docker Compose plugin
apt-get install -y docker-compose-plugin
```

### 3. Upload the project

```bash
# From your local machine
scp -r vinyl-collection/ root@your-server-ip:/home/vinyl-collection
```

Or use git:

```bash
ssh root@your-server-ip
git clone <your-repo> /home/vinyl-collection
```

### 4. Configure environment

```bash
cd /home/vinyl-collection
cp .env.example .env
nano .env   # Fill in all values, set DOMAIN=yourdomain.com
```

### 5. Set up HTTPS with Certbot

First, start Nginx with HTTP only to complete the ACME challenge:

```bash
# Temporarily comment out the HTTPS server block in nginx/nginx.conf
# and only keep the HTTP server with the certbot location block

docker compose up nginx -d

# Install certbot on the host
apt-get install -y certbot

certbot certonly --webroot \
  -w /var/lib/docker/volumes/vinyl-collection_certbot_www/_data \
  -d yourdomain.com \
  --email your@email.com \
  --agree-tos \
  --non-interactive
```

Then restore the full `nginx.conf` with the HTTPS server block and restart:

```bash
docker compose restart nginx
```

### 6. Run the database migration

```bash
docker compose up postgres -d
sleep 5  # Wait for postgres to be ready

docker compose exec postgres psql -U vinyl_user -d vinyl_collection << 'EOF'
$(cat backend/src/db/migrations/001_init.sql)
EOF
```

### 7. Start everything

```bash
docker compose up -d --build
```

### 8. Auto-renew SSL certificates

Add a cron job on the host:

```bash
crontab -e
# Add:
0 3 * * * certbot renew --quiet && docker compose -f /home/vinyl-collection/docker-compose.yml restart nginx
```

---

## Environment Variables Reference

| Variable | Description |
|---|---|
| `DB_PASSWORD` | PostgreSQL password for `vinyl_user` |
| `DISCOGS_TOKEN` | Discogs personal access token |
| `API_KEY` | Secret key for frontend→backend authentication |
| `DOMAIN` | Your domain name (used in nginx.conf) |

---

## Sign in with Apple & iCloud (migration in progress)

Each Apple account keeps its own collection in its **iCloud private database** (CloudKit).
The server stores no collection for these accounts: it verifies identity, proxies Discogs
and computes recommendations from the collection the client sends.

| Variable | Description |
|---|---|
| `APPLE_CLIENT_IDS` | Accepted audiences for Apple identity tokens (app bundle id, Services ID), comma-separated |
| `CLOUDKIT_CONTAINER` | CloudKit container id, e.g. `iCloud.com.clhv.vinyl` |
| `CLOUDKIT_ENVIRONMENT` | `development` or `production` |
| `CLOUDKIT_API_TOKEN` | API token from CloudKit Console, with the site's domain allowed |
| `CLOUDKIT_ORIGIN` | The site's address, e.g. `https://yourdomain.com`. Apple only accepts a domain-restricted token from an allowed origin, including the server's own check of web sign-ins. If unset, the browser's `Origin` header is used. |
| `LEGACY_LOGIN_ENABLED` | Off unless set to `true`. The old password access is retired: the website no longer offers it, and the `x-api-key` header and old personal sessions are refused. Set it to `true` only for a last **Importer ma collection existante** from the old server collection. |

Until these are set, `/api/auth/apple` and `/api/auth/cloudkit` answer `503`; only the
discovery (test) mode works.

The Postgres → iCloud import is a **one-time** step for the original collection. After it,
the Postgres table is no longer read or written by Apple accounts; every other user only ever
uses their own iCloud.

### Setting up CloudKit (once)

1. In the Apple Developer portal, create the iCloud container (e.g. `iCloud.com.clhv.vinyl`).
2. In **CloudKit Console → API Access → API Tokens**, create a token. Allow your site's
   domain and set the sign-in callback to **postMessage**. Put it in `CLOUDKIT_API_TOKEN`.
   The token is public by design (sent to the browser by `/api/auth/config`); Apple only
   accepts it from the allowed domains.
3. In **CloudKit Console → Schema → Import Schema…**, import `ios/CloudKit/schema.ckdb`
   (record types `Vinyl` and `Wish`). The website cannot create record types itself:
   without them every save fails with *could not find record_type*.
4. Before switching `CLOUDKIT_ENVIRONMENT` to `production`, deploy the schema to production
   in CloudKit Console.

Schema shared by the website and the app: private database, custom zone `Collection`,
record type `Vinyl` (plus `Wish` for the app's wishlist, ignored by the website), record name `discogs-<id>` (or `vinyl-<uuid>` / `legacy-<id>`), fields
`title artist year originalYear genre coverURL barcode discogsID masterID musicbrainzID discogsRating
discogsRatingCount notes addedAt legacyID`. `year` is the pressing's year, `originalYear` the
album's first release (Discogs master), filled in the background by both clients.

**New field `originalYear`:** import `ios/CloudKit/schema.ckdb` again in CloudKit Console
(development), then deploy the schema to production before releasing this version.

**Sharing:** the iPhone app shares the whole `Collection` zone (zone-wide `CKShare`, read-only)
with family and friends; they see it in their own app (shared database). The website does not
show shared collections.

**Importing the existing collection:** sign in with Apple on the website, open **Réglages →
Compte → Importer ma collection existante**, and enter the old username and password.
Vinyls already in iCloud are skipped, so it can be run again safely.

Session modes: `personal` (legacy, Postgres), `test` (in memory, 2h), `apple` (iCloud).
Routes that touch the Postgres collection answer `409 { storage: "icloud" }` to `apple` sessions;
search and discography return `inCollection: null` so the client checks ownership locally.

---

## API Endpoints

All endpoints except health and `/api/auth/*` require `Authorization: Bearer <token>` (or the legacy `x-api-key` header).

| Method | Path | Description |
|---|---|---|
| `GET` | `/api/health` | Health check (no auth) |
| `GET` | `/api/collection` | List collection (`?search=`) |
| `POST` | `/api/collection` | Add vinyl |
| `DELETE` | `/api/collection/:id` | Remove vinyl |
| `GET` | `/api/collection/check/:barcode` | Check if barcode in collection |
| `GET` | `/api/search/barcode/:barcode` | Search by barcode |
| `GET` | `/api/search/query?artist=&album=` | Search by text |
| `GET` | `/api/discography/:artistName` | Artist discography ranked |
| `GET` | `/api/auth/config` | Sign-in methods offered (no auth) |
| `POST` | `/api/auth/apple` | `{ identityToken }` from Sign in with Apple → session |
| `POST` | `/api/auth/cloudkit` | `{ ckWebAuthToken }` from CloudKit JS → session |
| `GET` | `/api/search/master/:releaseId` | Discogs master id of a release (iCloud clients) |
| `GET` | `/api/search/details/:id?type=&title=` | Tracklist and original year of an album |
| `GET` | `/api/import/discogs/:username?list=collection\|wants&page=` | A public Discogs collection or wantlist, 100 per page (nothing stored) |
| `POST` | `/api/recommendations` | `{ vinyls: [...] }` → recommendations (iCloud accounts) |
| `GET` | `/api/collection/export` | Legacy collection export for the iCloud import (personal only) |

---

## Project Structure

```
vinyl-collection/
├── docker-compose.yml
├── .env.example
├── nginx/nginx.conf
├── backend/
│   ├── Dockerfile
│   ├── package.json
│   └── src/
│       ├── index.js
│       ├── db/
│       │   ├── index.js
│       │   └── migrations/001_init.sql
│       ├── routes/
│       │   ├── collection.js
│       │   ├── search.js
│       │   └── discography.js
│       ├── services/
│       │   ├── discogs.js
│       │   └── musicbrainz.js
│       └── middleware/auth.js
└── frontend/
    ├── Dockerfile
    ├── package.json
    ├── public/
    │   ├── index.html
    │   └── manifest.json
    └── src/
        ├── index.js
        ├── App.js
        ├── components/
        │   ├── AlbumCard.js
        │   ├── BarcodeScanner.js
        │   ├── CollectionGrid.js
        │   ├── DiscographyRank.js
        │   └── SearchBar.js
        ├── pages/
        │   ├── Home.js
        │   ├── Scanner.js
        │   ├── Search.js
        │   ├── AlbumDetail.js
        │   └── Discography.js
        ├── services/api.js
        └── styles/App.css
```

---

## Troubleshooting

**Camera not working on iOS Safari**: Ensure the site is served over HTTPS. Camera access requires a secure context.

**Discogs rate limiting**: The free Discogs API allows 60 requests/minute. The backend rate limiter is set conservatively to stay within this.

**Database connection errors**: Check that `DB_PASSWORD` in `.env` matches what PostgreSQL was initialized with. If you change it, you need to recreate the postgres volume: `docker compose down -v && docker compose up -d`.

**CORS errors in development**: Set `REACT_APP_API_URL=http://localhost:3001` in `frontend/.env.local` and run the backend directly with `npm run dev`.
