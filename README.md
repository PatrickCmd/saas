# Consultation App

AI-powered medical consultation summarizer. Doctors enter patient visit notes and receive a structured summary, next steps, and a draft patient email — streamed in real-time via OpenAI.

## Architecture

```
Frontend (Next.js / React)        Backend (FastAPI / Python)
┌─────────────────────────┐       ┌──────────────────────────┐
│ pages/index.tsx  - home  │       │ api/server.py            │
│ pages/product.tsx - form │──SSE──│  POST /api/consultation  │──► OpenAI
│ Clerk auth (client-side) │       │  Clerk JWT verification  │
│ Tailwind CSS + Markdown  │       │  GET  /health            │
└─────────────────────────┘       └──────────────────────────┘
```

**Frontend**: Next.js 16 (Pages Router), static export, Clerk auth (Core 3), Tailwind CSS v4, react-markdown  
**Backend**: FastAPI + Uvicorn, OpenAI streaming, Clerk JWT auth  
**Infra**: Multi-stage Docker build → AWS ECR → AWS App Runner

### Clerk Authentication (Core 3)

The frontend uses Clerk's latest SDK where `SignedIn`, `SignedOut`, and `Protect` are replaced by a single `<Show>` component:

```tsx
// Auth state gating
<Show when="signed-in">...</Show>
<Show when="signed-out">...</Show>

// Plan-based gating (replaces <Protect plan="...">)
<Show when={{ plan: "premium_subscription" }} fallback={<PricingTable />}>
  <ConsultationForm />
</Show>
```

The `<ClerkProvider>` is configured with `cssLayerName: 'clerk'` and `globals.css` declares `@layer theme, base, clerk, components, utilities;` so Tailwind v4 utility classes correctly override Clerk's styles.

## Prerequisites

- Node.js 22+
- Python 3.12+
- Docker (for containerised runs)
- AWS CLI configured with profile `aiengineer`

## Environment Variables

Copy `.env.example` or create `.env`:

```
NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY=pk_test_...
CLERK_SECRET_KEY=sk_test_...
CLERK_JWKS_URL=https://.../.well-known/jwks.json
OPENAI_API_KEY=sk-proj-...
DEFAULT_AWS_REGION=us-east-1
AWS_ACCOUNT_ID=123456789012
```

## Running Locally (without Docker)

**Frontend** (port 3000):

```bash
npm install
npm run dev
```

**Backend** (port 8000):

```bash
pip install -r requirements.txt
uvicorn api.server:app --reload --port 8000
```

## Running with Docker

### Load Environment Variables

**Mac/Linux** (Terminal):
```bash
export $(cat .env | grep -v '^#' | xargs)
```

```bash
docker build \
  --build-arg NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY="$NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY" \
  -t consultation-app .

docker run --rm -p 8000:8000 \
  -e CLERK_SECRET_KEY="$CLERK_SECRET_KEY" \
  -e CLERK_JWKS_URL="$CLERK_JWKS_URL" \
  -e OPENAI_API_KEY="$OPENAI_API_KEY" \
  consultation-app
```

The app serves both frontend and API on `http://localhost:8000`.

## Live

https://healthapp.patrickcmd.dev

## AWS Deployment

All scripts live in `bin/`, load config from `.env`, and use `--profile aiengineer`.

### Deploy (in order)

| Step | Script | What it does |
|------|--------|--------------|
| 1 | `./bin/create-ecr-repo.sh` | Creates the `consultation-app` ECR repository |
| 2 | `./bin/push-to-ecr.sh` | Builds linux/amd64 image, tags, and pushes to ECR |
| 3 | `./bin/create-apprunner-service.sh` | Creates IAM role, auto-scaling config, and App Runner service |
| 4 | `./bin/apprunner-custom-domain.sh link` | Links `healthapp.patrickcmd.dev` and creates Route53 records |

### Manage

```bash
# Check custom domain status
./bin/apprunner-custom-domain.sh status

# Pause service (saves compute costs)
./bin/apprunner-pause-resume.sh pause

# Resume service
./bin/apprunner-pause-resume.sh resume

# Check service status
./bin/apprunner-pause-resume.sh status
```

### Budget Alerts

```bash
./bin/create-budget-alerts.sh
```

Creates three monthly cost budgets ($1, $5, $10) with email notifications at 85% actual, 100% actual, and 100% forecasted spend. Set `BUDGET_ALERT_EMAIL` in `.env` or the script will prompt for it. If you hit $10, pause the service immediately.

### Tear down

```bash
# Remove custom domain and Route53 records
./bin/apprunner-custom-domain.sh unlink

# Delete the App Runner service
./bin/delete-apprunner-service.sh
```
