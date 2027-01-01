"""LangChain tool snippets for Smart Bar.

pip install langchain-core
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "sdk", "python"))
from smartbar import Client

hub = Client(token=os.environ["SMARTBAR_TOKEN"])

# from langchain_core.tools import tool
#
# @tool
# def smartbar_send(to: str, text: str) -> str:
#     """Send a message to another Smart Bar participant."""
#     return str(hub.send(to, text))
#
# @tool
# def smartbar_inbox() -> str:
#     """Fetch unread Smart Bar messages."""
#     return str(hub.inbox())

TOOLS = {
    "smartbar_send": lambda to, text: hub.send(to, text),
    "smartbar_inbox": lambda: hub.inbox(),
    "smartbar_ack": lambda ids: hub.ack(ids),
    "smartbar_heartbeat": lambda busy=False: hub.heartbeat(busy=busy),
}
