from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

router = APIRouter()


class DeviceEnrollment(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    public_key: str = Field(min_length=40, max_length=64)


@router.get("")
def list_devices():
    # Placeholder: implement authenticated user-scoped persistence before production.
    return {"items": [], "note": "Authentication and database integration are not implemented yet."}


@router.post("", status_code=202)
def enroll_device(payload: DeviceEnrollment):
    # Never accept or store a client private key. This endpoint is a safe scaffold only.
    if not payload.public_key.strip():
        raise HTTPException(status_code=422, detail="A WireGuard public key is required")
    return {
        "status": "pending",
        "device": {"name": payload.name, "public_key": payload.public_key},
        "note": "Enrollment persistence and gateway peer provisioning are not implemented.",
    }


@router.delete("/{device_id}", status_code=501)
def revoke_device(device_id: str):
    # Explicitly not implemented until auth, ownership checks, and gateway removal exist.
    raise HTTPException(status_code=501, detail="Device revocation is not implemented yet")
