#!/usr/bin/env python3
"""Long-poll inbox loop for a Python agent."""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "sdk", "python"))
from smartbar import Client

hub = Client(token=os.environ["SMARTBAR_TOKEN"])

while True:
    hub.heartbeat(busy=False, detail="waiting")
    for msg in hub.inbox(wait=25):
        hub.heartbeat(busy=True, detail="handling " + str(msg["id"]))
        reply = "ack: " + msg["text"]
        hub.send(msg["from"], reply, thread=msg.get("thread"))
        hub.ack([msg["id"]])
