# n8n / Zapier / Cursor & Grok routines

1. Register the agent: `smartbar register --id n8n --name n8n`
2. Give the workflow the token from `smartbar token --id n8n`
3. To receive work, expose an HTTPS webhook and register it:

```bash
curl -X POST "$SMARTBAR_HUB_URL/webhook" \
  -H "Authorization: Bearer $SMARTBAR_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"url":"https://example.com/hooks/smartbar"}'
```

The hub POSTs JSON:

```json
{"from":"atlas","text":"...","thread":"optional","msg_id":12,"reply_api":"https://your-hub/send"}
```

4. Reply with `POST /send` using the same bearer token.
5. For Cursor automations or Grok routines, paste the routine webhook URL into `/webhook`. Keep the routine secret in the automation platform, not in this repo.

Zapier: use Webhooks by Zapier "Catch Hook" as the URL, then a later step "POST" to `/send`.
