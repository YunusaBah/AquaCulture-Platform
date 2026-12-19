# Platform administrator application workflow

All routes below require a valid Supabase access token whose trusted `app_metadata.platform_role` is exactly `PLATFORM_ADMIN`. Never set this claim from a public registration form or user-editable metadata.

Base path: `/api/v1/admin`

| Method | Route | Purpose |
|---|---|---|
| GET | `/applications?status=PENDING` | List up to 100 applications, optionally filtered by status |
| PATCH | `/applications/:applicationId/status` | Move an application through an allowed review transition |
| POST | `/applications/:applicationId/payments` | Record a manually received payment reference |
| GET | `/applications/:applicationId/payments` | List private payment records and evidence for administrator review |
| PATCH | `/applications/:applicationId/payments/:paymentId/review` | Mark a submitted payment VERIFIED or REJECTED |
| POST | `/applications/:applicationId/approve` | Invite the owner and atomically provision the farm tenant |

## Approval safeguards

- A public application never creates an auth account, farm, membership, or dashboard session.
- Payment records are separate from operational farm finance.
- Payment evidence is returned only by an authenticated platform-admin endpoint.
- The approval RPC refuses applications outside PAYMENT_REVIEW and requires at least one VERIFIED payment.
- The database RPC creates the farm and its OWNER membership in one database transaction.
- A deferred database constraint enforces exactly one owner membership at commit.
- Each auth user can belong to only one farm.
- The server checks the admin claim before using its service-role client.
- Service-role credentials must remain server-side.

## Operational setup

A platform administrator must be provisioned by a trusted operator through Supabase Auth app metadata. Do not expose an endpoint that lets users assign themselves the platform role. Configure the API's Supabase URL, publishable key, and secret key in the deployment environment.

The payment endpoint records a payment reference and optional evidence URL; it does not verify money automatically. An administrator must independently inspect the payment and explicitly mark it VERIFIED. Marketplace checkout/payment is not part of this workflow.
