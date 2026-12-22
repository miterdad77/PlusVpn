"""Minimal, tightly scoped WireGuard gateway adapter."""
import os
import subprocess

WG_INTERFACE = os.getenv("WIREGUARD_INTERFACE", "").strip()
WG_ADDRESS_PREFIX = os.getenv("WIREGUARD_ADDRESS_PREFIX", "10.77").strip()

class GatewayNotConfigured(RuntimeError):
    pass

class GatewayOperationError(RuntimeError):
    pass

def _run_wg(args: list[str]) -> None:
    if not WG_INTERFACE:
        raise GatewayNotConfigured("WIREGUARD_INTERFACE is not configured")
    try:
        result = subprocess.run(
            ["wg", "set", WG_INTERFACE, *args],
            check=False, capture_output=True, text=True, timeout=10,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise GatewayOperationError("WireGuard command could not be completed") from exc
    if result.returncode:
        raise GatewayOperationError("WireGuard gateway rejected the peer operation")

def provision_peer(public_key: str, device_id: int) -> None:
    if not 1 <= device_id <= 65534:
        raise GatewayOperationError("Device ID is outside the supported address pool")
    if not WG_ADDRESS_PREFIX or "/" in WG_ADDRESS_PREFIX:
        raise GatewayOperationError("Invalid gateway address prefix configuration")
    allowed_ip = f"{WG_ADDRESS_PREFIX}.{device_id // 256}.{device_id % 256}/32"
    _run_wg(["peer", public_key, "allowed-ips", allowed_ip])

def remove_peer(public_key: str) -> None:
    _run_wg(["peer", public_key, "remove"])
