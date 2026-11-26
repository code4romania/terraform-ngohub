# NGO Hub own login on staging

Switches NGO Hub staging from Cognito to its own passwordless login (emailed link + 6-digit code)
and makes it an OpenID Connect provider at `id-staging.<root_domain>`. Staging only: production
ignores the switch.

Merging this changes nothing: `ngohub_own_auth_enabled` defaults to `false`. It takes effect when the
variable is set to `true` in the staging workspace.

## Before

- Staging runs an onghub image with the feature (`2.1.0-rc.1` or later) and the Amplify branch
  (`develop`) contains it.
- No user emails that differ only by case:
  `SELECT lower(email), count(*) FROM "user" GROUP BY 1 HAVING count(*) > 1;` returns no rows
  (checked 2 Dec 2026). The backend refuses to start otherwise.

## 1. Generate the keys

Whoever adds them to the workspace generates them, so they are never sent to anyone. The command
connects to nothing (no database, no AWS): it only uses Node's crypto and writes a file.

In an onghub checkout (`develop`, Node 22):

```
cd backend && npm ci && npm run build
npm run oidc:generate-keys -- --env staging --out ngohub-staging.auto.tfvars
```

Or from the staging image, without a checkout:

```
docker run --rm -v "$PWD":/out <ecr>/onghub:2.1.0-rc.1 \
  node dist/commands/oidc-generate-keys.js --env staging --out /out/ngohub-staging.auto.tfvars
```

The file (mode 0600) holds `ngohub_jwt_private_key`, `ngohub_jwt_public_key`, `ngohub_jwt_key_id`,
`ngohub_auth_token_key`, `ngohub_oidc_jwks`, `ngohub_oidc_cookie_keys`. Keep it out of git and chat,
and delete it once the values are in the workspace.

## 2. Terraform Cloud, staging workspace

1. Add the six values as **sensitive** terraform variables.
2. Optional: `ngohub_mail_allowlist` (e.g. `*@code4.ro,someone@example.com`) so only those addresses
   get email from staging.
3. Set `ngohub_own_auth_enabled = true`.
4. Plan. Expected, and nothing else for NGO Hub:
   - create `aws_secretsmanager_secret.ngohub_auth[0]` and its version;
   - update the NGO Hub task definition: new environment (`OIDC_ISSUER`, `CORS_ORIGINS`, ...) and
     secrets (`JWT_PRIVATE_KEY`, `AUTH_TOKEN_KEY`, `OIDC_JWKS`, ...), ECS Exec on;
   - load balancer rule and DNS record for `id-staging.<root_domain>` (the wildcard certificate covers it);
   - Amplify: `REACT_APP_OWN_AUTH`, `REACT_APP_OIDC_ISSUER`, custom security headers.
   A missing key fails the plan with a precondition error naming the six variables.
5. Apply, then start a new Amplify build of `develop` so the SPA picks up the new variables.

## 3. Check

- `https://api-staging.<root>/health` → `OK`.
- `https://id-staging.<root>/.well-known/openid-configuration` → JSON with
  `"issuer": "https://id-staging.<root>"`.
- `https://app-staging.<root>/login` asks for an email, then a code arrives by email; the code (or
  the link) logs in.

## 4. One-off commands (ECS Exec)

```
aws ecs execute-command --cluster <cluster> --task <ngohub task id> --container <container> \
  --interactive --command "sh"
```

Inside the container:

- `npm run auth:migrate -- --dry-run`: how many users would be migrated. Optional on staging: a
  user's login record is also created at their first login. Without `--dry-run` it queues the
  "how you log in now" email to every user, held until `--release`.
- Register VIC as a client (needed for "Continue with NGO Hub" in VIC; the VIC side is a separate
  change):
  ```
  npm run oidc:register-client -- --client-id vic --first-party \
    --application-id <VIC's id in the application table> \
    --scopes "openid email profile organization" \
    --redirect-uri https://vic-staging.<root>/login/ngohub/callback \
    --redirect-uri http://localhost:5173/login/ngohub/callback
  ```
  `--scopes` is required: without it the client only gets `openid email profile`, and VIC (which
  asks for `organization`) fails with `invalid_scope`. The localhost redirect is for VIC's local
  development and works only on staging (`OIDC_ALLOW_LOCALHOST_REDIRECTS`). With `--application-id`
  the login email says "în VIC prin NGO Hub". It prints the client secret once; it goes to VIC's
  staging settings (section 5).

## 5. VIC: "Continuă cu NGO Hub"

Needs NGO Hub's own login on (sections 1–3) and a VIC image and Amplify branch (`develop`) with
the feature (vic PR #747, a `v2.0.0-rc.N` tag after it). Off, VIC is unchanged.

1. Register VIC as a client (section 4) and keep the printed secret.
2. Staging workspace: `vic_ngohub_client_secret` (**sensitive**) = that secret, then
   `vic_ngohub_login_enabled = true` (or merge the change that turns it on).
3. Plan. Expected, and nothing else for VIC:
   - the VIC task definition gets `NGOHUB_ISSUER` (`https://id-staging.<root>`), `NGOHUB_CLIENT_ID`
     (`vic`), `NGOHUB_REDIRECT_URI`, `NGOHUB_LOGO_HOSTS` and the secret `NGOHUB_CLIENT_SECRET`;
   - the `vic_auth` secret gets the `ngohub_oidc_client_secret` key;
   - VIC's Amplify app gets `VITE_NGOHUB_ENABLED`.
   Without the secret the plan stops with a precondition error.
4. Apply, then start a new Amplify build of VIC's `develop`.
5. Check: `https://vic-staging.<root>/login` shows "Continuă cu NGO Hub"; it goes to NGO Hub's login
   (the staging basic auth comes first), the email says "în VIC prin NGO Hub", and after the code the
   browser is back in VIC, logged in as the NGO's admin (or on the prefilled registration for an NGO
   VIC does not know yet).

Rollback: `vic_ngohub_login_enabled = false` and apply; the button disappears after the next Amplify
build. A new secret: `oidc:register-client -- --client-id vic --rotate`, then update the variable.

## Rollback

Set `ngohub_own_auth_enabled = false` and apply: the task runs with Cognito again and the new tables
stay unused. The secret and keys can stay in the workspace.
