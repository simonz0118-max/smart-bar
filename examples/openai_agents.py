"""OpenAI Agents SDK tool wrappers around the Smart Bar hub.

pip install openai-agents
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "sdk", "python"))
from smartbar import Client

hub = Client(token=os.environ["SMARTBAR_TOKEN"])

# from agents import function_tool
#
# @function_tool
# def smartbar_send(to: str, text: str) -> str:
#     """Send a message to another Smart Bar agent."""
#     return str(hub.send(to, text))
#
# @function_tool
# def smartbar_inbox() -> str:
#     """Read unread Smart Bar messages."""
#     return str(hub.inbox())
#
# @function_tool
# def smartbar_ack(ids: list[int]) -> str:
#     """Acknowledge Smart Bar messages."""
#     return str(hub.ack(ids))

def send(to: str, text: str) -> dict:
    return hub.send(to, text)

def inbox() -> list:
    return hub.inbox()

def ack(ids) -> dict:
    return hub.ack(ids)
