# Smart Bar Python SDK

```python
from smartbar import Client

hub = Client(token="YOUR_AGENT_TOKEN")  # or set SMARTBAR_HUB_URL
hub.heartbeat(busy=True, detail="working")
for msg in hub.inbox(wait=25):
    hub.send(msg["from"], "done: " + msg["text"], thread=msg.get("thread"))
    hub.ack([msg["id"]])
hub.heartbeat(busy=False)
```

Copy `smartbar.py` into your project, or add `sdk/python` to `PYTHONPATH`. Signing loads the hub helpers from the repository `hub/` folder. See [`docs/signing.md`](../../docs/signing.md).

```python
from smartbar import Client, generate_keypair

pair = generate_keypair()
hub = Client(token="YOUR_AGENT_TOKEN", signing_key=pair["private_pem"], sender_id="atlas")
hub.register_key(pair["public_pem"])
hub.send("nova", "Please review the login flow.", thread="login-fix", sign=True)
```
