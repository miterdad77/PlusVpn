import base64
import binascii

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from app.db import get_db
from app.models import Device, User
from app.routes.auth import get_current_user
from app.gateway import GatewayNotConfigured, GatewayOperationError, provision_peer, remove_peer

router = APIRouter()


class DeviceEnrollment(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    public_key: str = Field(min_length=1, max_length=64)


def validate_wireguard_public_key(value: str) -> str:
    key = value.strip()
    try:
        decoded = base64.b64decode(key, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail="Public key must be valid Base64")

    if len(decoded) != 32 or base64.b64encode(decoded).decode("ascii") != key:
        raise HTTPException(
            status_code=422,
            detail="WireGuard public key must be canonical Base64 encoding of 32 bytes",
        )
    return key


@router.get("")
def list_devices(db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    rows = db.query(Device).filter(Device.owner_id == user.id).order_by(Device.id.desc()).all()
    return {"items": [{"id": row.id, "name": row.name, "public_key": row.public_key,
                       "status": row.status, "created_at": row.created_at.isoformat()} for row in rows]}


@router.post("", status_code=201)
def enroll_device(payload: DeviceEnrollment, db: Session = Depends(get_db),
                  user: User = Depends(get_current_user)):
    key = validate_wireguard_public_key(payload.public_key)
    name = payload.name.strip()
    if not name:
        raise HTTPException(status_code=422, detail="A device name is required")
    if db.query(Device).filter(Device.public_key == key).first():
        raise HTTPException(status_code=409, detail="Public key is already enrolled")
    device = Device(owner_id=user.id, name=name, public_key=key, status="pending")
    db.add(device)
    db.commit()
    db.refresh(device)

    try:
        provision_peer(device.public_key, device.id)
    except GatewayNotConfigured:
        return {"id": device.id, "name": device.name, "public_key": device.public_key,
                "status": "pending", "note": "Saved; gateway is not configured, so peer was not provisioned."}
    except GatewayOperationError:
        return {"id": device.id, "name": device.name, "public_key": device.public_key,
                "status": "pending", "note": "Saved; gateway provisioning failed. Check gateway configuration before retrying."}

    device.status = "active"
    db.commit()
    return {"id": device.id, "name": device.name, "public_key": device.public_key,
            "status": "active", "note": "Peer provisioned on the configured WireGuard gateway."}


@router.delete("/{device_id}")
def revoke_device(device_id: int, db: Session = Depends(get_db),
                  user: User = Depends(get_current_user)):
    device = db.query(Device).filter(Device.id == device_id, Device.owner_id == user.id).first()
    if device is None:
        raise HTTPException(status_code=404, detail="Device not found")
    try:
        remove_peer(device.public_key)
    except GatewayNotConfigured:
        raise HTTPException(status_code=503, detail="Gateway is not configured; device was not revoked")
    except GatewayOperationError:
        raise HTTPException(status_code=502, detail="Gateway peer removal failed; device was not revoked")
    db.delete(device)
    db.commit()
    return {"id": device_id, "status": "revoked"}
