"""Announce the hub on the local network with Bonjour, so other Macs find it without an address.

Uses the system's own DNS-SD library through ctypes. macOS always has it, and Linux has it when
Avahi's compatibility library is installed. Without it the hub works as usual and is just not announced.
"""
from __future__ import annotations

import ctypes
import ctypes.util
import select
import socket
import sys
import threading
from typing import Callable, Optional

SERVICE_TYPE = "_smartbar._tcp"
POLICY_DENIED = -65570  # macOS: the person has not allowed local network access

_Callback = ctypes.CFUNCTYPE(
    None,
    ctypes.c_void_p,
    ctypes.c_uint32,
    ctypes.c_int32,
    ctypes.c_char_p,
    ctypes.c_char_p,
    ctypes.c_char_p,
    ctypes.c_void_p,
)


def _library() -> Optional[ctypes.CDLL]:
    names = ["/usr/lib/libSystem.B.dylib"] if sys.platform == "darwin" else [ctypes.util.find_library("dns_sd") or ""]
    for name in names:
        if not name:
            continue
        try:
            lib = ctypes.CDLL(name)
            lib.DNSServiceRegister.restype = ctypes.c_int32
            lib.DNSServiceRegister.argtypes = [
                ctypes.POINTER(ctypes.c_void_p),
                ctypes.c_uint32,
                ctypes.c_uint32,
                ctypes.c_char_p,
                ctypes.c_char_p,
                ctypes.c_char_p,
                ctypes.c_char_p,
                ctypes.c_uint16,
                ctypes.c_uint16,
                ctypes.c_char_p,
                _Callback,
                ctypes.c_void_p,
            ]
            lib.DNSServiceRefSockFD.restype = ctypes.c_int
            lib.DNSServiceRefSockFD.argtypes = [ctypes.c_void_p]
            lib.DNSServiceProcessResult.restype = ctypes.c_int32
            lib.DNSServiceProcessResult.argtypes = [ctypes.c_void_p]
            lib.DNSServiceRefDeallocate.restype = None
            lib.DNSServiceRefDeallocate.argtypes = [ctypes.c_void_p]
            return lib
        except (OSError, AttributeError):
            continue
    return None


def txt_record(values: dict[str, str]) -> bytes:
    """Encode key=value pairs the way DNS expects: each entry is prefixed with its length."""
    out = b""
    for key, value in values.items():
        entry = f"{key}={value}".encode()[:255]
        out += bytes([len(entry)]) + entry
    return out


def service_name(name: str) -> str:
    """Bonjour names are limited to 63 bytes. Cut without splitting a character."""
    return name.encode()[:63].decode(errors="ignore").strip() or "Smart Bar"


class Announcer:
    """state is "off", "starting", "on", "denied" (no permission), or "unavailable"."""

    def __init__(self, library: Callable[[], Optional[ctypes.CDLL]] = _library) -> None:
        self._library = library
        self._lock = threading.Lock()
        self._stop: Optional[threading.Event] = None
        self.state = "off"

    def start(self, name: str, port: int, values: dict[str, str]) -> None:
        self.stop()
        lib = self._library()
        if lib is None:
            self.state = "unavailable"
            return
        stop = threading.Event()
        with self._lock:
            self._stop = stop
            self.state = "starting"
        threading.Thread(target=self._run, args=(lib, stop, service_name(name), port, values), daemon=True).start()

    def _run(self, lib: ctypes.CDLL, stop: threading.Event, name: str, port: int, values: dict[str, str]) -> None:
        def registered(_ref, _flags, error, _name, _type, _domain, _context) -> None:
            self._set(stop, "on" if error == 0 else "denied" if error == POLICY_DENIED else "unavailable")

        callback = _Callback(registered)
        ref = ctypes.c_void_p()
        txt = txt_record(values)
        error = lib.DNSServiceRegister(
            ctypes.byref(ref), 0, 0, name.encode(), SERVICE_TYPE.encode(), None, None,
            socket.htons(port), len(txt), txt, callback, None,
        )
        if error != 0:
            self._set(stop, "denied" if error == POLICY_DENIED else "unavailable")
            return
        try:
            fd = lib.DNSServiceRefSockFD(ref)
            while not stop.is_set():
                ready, _, _ = select.select([fd], [], [], 1.0)
                if ready and lib.DNSServiceProcessResult(ref) != 0:
                    self._set(stop, "denied" if self.state == "denied" else "unavailable")
                    break
        finally:
            lib.DNSServiceRefDeallocate(ref)

    def _set(self, owner: threading.Event, state: str) -> None:
        with self._lock:
            if self._stop is owner and not owner.is_set():
                self.state = state

    def stop(self) -> None:
        with self._lock:
            if self._stop:
                self._stop.set()
            self._stop = None
            self.state = "off"
