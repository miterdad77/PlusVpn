from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from app.db import Base, engine
from app import models  # noqa: F401 - register ORM tables
from app.routes import auth, devices, health

# Create tables for the starter app. Production should use Alembic migrations.
Base.metadata.create_all(bind=engine)

app = FastAPI(title="PlusVpn Control Plane", version="0.2.0",
              description="Starter API for accounts and persistent device enrollment.")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["http://localhost", "http://127.0.0.1"],
    allow_credentials=False,
    allow_methods=["GET", "POST", "DELETE"],
    allow_headers=["Authorization", "Content-Type"],
)
app.include_router(health.router, tags=["health"])
app.include_router(auth.router, prefix="/v1/auth", tags=["auth"])
app.include_router(devices.router, prefix="/v1/devices", tags=["devices"])

@app.get("/")
def root():
    return {"service": "PlusVpn Control Plane", "version": "0.2.0", "status": "development"}
