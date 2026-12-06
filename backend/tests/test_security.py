import jwt
import pytest

from app.security import create_access_token, decode_access_token, hash_password, verify_password


def test_password_hash_is_not_plaintext_and_verifies():
    encoded = hash_password("Correct-Horse-Battery-42")
    assert encoded != "Correct-Horse-Battery-42"
    assert verify_password("Correct-Horse-Battery-42", encoded)
    assert not verify_password("wrong-password", encoded)


def test_access_token_round_trip():
    token, expires = create_access_token("user-123")
    assert expires > 0
    assert decode_access_token(token) == "user-123"


def test_invalid_token_is_rejected():
    with pytest.raises(jwt.InvalidTokenError):
        decode_access_token("not-a-jwt")
