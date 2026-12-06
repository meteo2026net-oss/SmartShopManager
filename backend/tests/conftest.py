import pytest

from app.database import Base, engine
import app.models  # noqa: F401 - register all ORM tables before metadata creation


@pytest.fixture(autouse=True)
def isolated_database():
    Base.metadata.create_all(bind=engine)
    yield
    Base.metadata.drop_all(bind=engine)
