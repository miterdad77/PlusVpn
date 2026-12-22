from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.routes import devices, health

app = FastAPI(
    title="PlusVpn Control Plane",
    version="0.1.0",
    description="Initial API scaffold for account/device management and VPN configuration provisioning.",
)

# Restrict origins before production deployment. This permissive setting is for local development only.
app.add_middleware(
    CORSMiddleware,
    allow_origins=["http://localhost", "http://127.0.0.1"],
    allow_credentials=True,
    allow_methods=["GET", "POST", "DELETE"],
    allow_headers=["Authorization", "Content-Type"],
)

app.include_router(health.router, tags=["health"])
app.include_router(devices.router, prefix="/v1/devices", tags=["devices"])


@app.get("/")
def root():
    return {"service": "PlusVpn Control Plane", "version": "0.1.0", "status": "scaffold"}
