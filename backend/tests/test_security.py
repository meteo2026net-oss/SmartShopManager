from uuid import uuid4

from app.security import create_access_token, decode_access_token, hash_password, verify_password


def test_password_hash_verifies_only_original_password():
    encoded = hash_password("a-long-test-password-123")
    assert verify_password("a-long-test-password-123", encoded)
    assert not verify_password("different-password-456", encoded)


def test_access_token_round_trip():
    user_id = uuid4()
    token, expires_in = create_access_token(user_id)
    assert expires_in > 0
    assert decode_access_token(token) == user_id
