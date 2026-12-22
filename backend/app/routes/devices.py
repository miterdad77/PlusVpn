from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
from app.db import get_db
from app.models import Device, User
from app.routes.auth import get_current_user

router = APIRouter()

class DeviceEnrollment(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    public_key: str = Field(min_length=40, max_length=64)

@router.get("")
def list_devices(db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    rows = db.query(Device).filter(Device.owner_id == user.id).order_by(Device.id.desc()).all()
    return {"items": [{"id": row.id, "name": row.name, "public_key": row.public_key,
                       "status": row.status, "created_at": row.created_at.isoformat()} for row in rows]}

@router.post("", status_code=201)
def enroll_device(payload: DeviceEnrollment, db: Session = Depends(get_db),
                  user: User = Depends(get_current_user)):
    key = payload.public_key.strip()
    if not key:
        raise HTTPException(status_code=422, detail="A WireGuard public key is required")
    if db.query(Device).filter(Device.public_key == key).first():
        raise HTTPException(status_code=409, detail="Public key is already enrolled")
    device = Device(owner_id=user.id, name=payload.name.strip(), public_key=key, status="pending")
    db.add(device)
    db.commit()
    db.refresh(device)
    return {"id": device.id, "name": device.name, "public_key": device.public_key,
            "status": device.status, "note": "Stored in database; gateway peer provisioning is not yet enabled."}

@router.delete("/{device_id}", status_code=501)
def revoke_device(device_id: int, db: Session = Depends(get_db),
                  user: User = Depends(get_current_user)):
    device = db.query(Device).filter(Device.id == device_id, Device.owner_id == user.id).first()
    if device is None:
        raise HTTPException(status_code=404, detail="Device not found")
    # Keep revocation disabled until WireGuard gateway removal is implemented atomically.
    raise HTTPException(status_code=501, detail="Gateway peer revocation is not implemented yet")
