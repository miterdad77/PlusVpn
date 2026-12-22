import os
from datetime import datetime, timedelta, timezone
from jose import JWTError, jwt
from pwdlib import PasswordHash

# Set a long random secret in deployment; fail closed outside development.
SECRET_KEY = os.getenv("JWT_SECRET_KEY", "")
ALGORITHM = "HS256"
TOKEN_MINUTES = int(os.getenv("ACCESS_TOKEN_MINUTES", "30"))
password_hash = PasswordHash.recommended()

def hash_password(password: str) -> str:
    return password_hash.hash(password)

def verify_password(password: str, hashed: str) -> bool:
    return password_hash.verify(password, hashed)

def create_access_token(subject: str) -> str:
    if not SECRET_KEY:
        raise RuntimeError("JWT_SECRET_KEY must be configured")
    expiry = datetime.now(timezone.utc) + timedelta(minutes=TOKEN_MINUTES)
    return jwt.encode({"sub": subject, "exp": expiry}, SECRET_KEY, algorithm=ALGORITHM)

def decode_subject(token: str) -> str:
    if not SECRET_KEY:
        raise JWTError("JWT_SECRET_KEY is not configured")
    payload = jwt.decode(token, SECRET_KEY, algorithms=[ALGORITHM])
    subject = payload.get("sub")
    if not subject:
        raise JWTError("Token subject missing")
    return subject
