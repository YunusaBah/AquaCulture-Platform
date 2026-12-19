# Platform administrator console

The React administrator workspace is served at `/admin`. It supports password sign-in, application queues, application detail review, manual payment-reference recording, payment verification/rejection, and farm approval with an owner invitation.

## Required web environment

Create `apps/web/.env` from `apps/web/.env.example` and set:

- `VITE_API_BASE_URL`: local API origin, normally `http://localhost:5000`.
- `VITE_SUPABASE_URL`: the dedicated AquaCulture Supabase project URL.
- `VITE_SUPABASE_PUBLISHABLE_KEY`: the project's publishable key.

Only the publishable key belongs in the browser. Never expose the Supabase secret/service-role key to Vite or browser code.

## Provisioning the first platform administrator

There is deliberately no public administrator registration or role-assignment endpoint.

1. A trusted operator creates or invites the initial administrator through Supabase Authentication.
2. The operator assigns the trusted application metadata claim `platform_role: PLATFORM_ADMIN` to that user using a trusted Supabase administrative process.
3. The user signs in at `/admin`.
4. The API independently validates the access token and checks the signed `app_metadata.platform_role` claim before any administrator route uses its server-side privileged client.

Do not put the role in `user_metadata`; users can edit that metadata. Do not expose the service-role/secret key to the browser. Keep a controlled record of who has administrator access.

## Review workflow

- New applications start as `PENDING`.
- An administrator can move an application to `AWAITING_PAYMENT` or reject it.
- A payment reference may be recorded for an application awaiting payment or under payment review.
- A submitted payment must be independently checked outside the platform before it is marked `VERIFIED` or `REJECTED`.
- Farm approval is enabled in the interface only when a verified payment is present. The API and database RPC enforce the same condition.
- Approval sends an owner invitation and provisions the farm plus its owner membership atomically.

The console does not expose private payment evidence publicly. Marketplace payment processing is not part of this onboarding workflow.
