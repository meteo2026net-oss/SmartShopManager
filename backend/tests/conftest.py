import pytest

from app.database import Base, engine
import app.models  # noqa: F401 - register all ORM tables before metadata creation
import app.commerce_models  # noqa: F401 - register commerce tables
import app.finance_models  # noqa: F401 - register finance tables
import app.ledger_models  # noqa: F401 - register accounting tables
import app.session_models  # noqa: F401 - register token revocation table


@pytest.fixture(autouse=True)
def isolated_database():
    Base.metadata.create_all(bind=engine)
    yield
    Base.metadata.drop_all(bind=engine)
