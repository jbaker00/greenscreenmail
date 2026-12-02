#!/bin/zsh
# Registers "GreenScreen Mail" with Microsoft (Entra ID) so "Sign in with Microsoft" works.
# Needs: `az login --allow-no-subscriptions` done first, signed in to YOUR OWN personal
# tenant — never an employer tenant. Forks: change NAME and REDIRECT to your bundle ID.
# Prints the Application (client) ID that goes in OAuthConfig.microsoftClientID.
set -euo pipefail

NAME="GreenScreen Mail"
REDIRECT="msauth.com.jamesbaker.greenscreenmail://auth"
GRAPH=00000003-0000-0000-c000-000000000000

echo "Signed in to tenant: $(az account show --query tenantId -o tsv)  as $(az account show --query user.name -o tsv)"

APP_ID=$(az ad app list --display-name "$NAME" --query "[0].appId" -o tsv)
if [[ -z "$APP_ID" ]]; then
  # Personal-account audience needs v2 tokens, so create as multi-org, set v2, then widen.
  APP_ID=$(az ad app create --display-name "$NAME" --sign-in-audience AzureADMultipleOrgs \
           --public-client-redirect-uris "$REDIRECT" --query appId -o tsv)
  echo "Created app $APP_ID"
else
  echo "App already exists: $APP_ID (updating it)"
fi
OBJ=$(az ad app show --id "$APP_ID" --query id -o tsv)

az rest --method PATCH --uri "https://graph.microsoft.com/v1.0/applications/$OBJ" \
  --headers Content-Type=application/json --body '{"api":{"requestedAccessTokenVersion":2}}'
az rest --method PATCH --uri "https://graph.microsoft.com/v1.0/applications/$OBJ" \
  --headers Content-Type=application/json \
  --body "{\"signInAudience\":\"AzureADandPersonalMicrosoftAccount\",\"isFallbackPublicClient\":true,\"publicClient\":{\"redirectUris\":[\"$REDIRECT\"]}}"

# Delegated Microsoft Graph permissions, ids looked up live (no hardcoded GUIDs).
ACCESS=""
for p in IMAP.AccessAsUser.All SMTP.Send offline_access openid email; do
  id=$(az ad sp show --id $GRAPH --query "oauth2PermissionScopes[?value=='$p'].id | [0]" -o tsv)
  [[ -n "$id" ]] || { echo "Could not find Graph permission $p"; exit 1; }
  ACCESS+="{\"id\":\"$id\",\"type\":\"Scope\"},"
done
az rest --method PATCH --uri "https://graph.microsoft.com/v1.0/applications/$OBJ" \
  --headers Content-Type=application/json \
  --body "{\"requiredResourceAccess\":[{\"resourceAppId\":\"$GRAPH\",\"resourceAccess\":[${ACCESS%,}]}]}"

echo
az ad app show --id "$APP_ID" --query "{name:displayName, audience:signInAudience, redirects:publicClient.redirectUris, permissions:length(requiredResourceAccess[0].resourceAccess)}" -o jsonc
echo "Application (client) ID: $APP_ID"
