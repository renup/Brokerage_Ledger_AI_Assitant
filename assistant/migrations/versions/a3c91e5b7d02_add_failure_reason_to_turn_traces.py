"""add failure reason to turn traces

Revision ID: a3c91e5b7d02
Revises: fff2f7290c6d
Create Date: 2026-12-19 09:00:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
# Needed because SQLModel columns appear in generated migrations as sqlmodel types
import sqlmodel


# revision identifiers, used by Alembic.
revision: str = 'a3c91e5b7d02'
down_revision: Union[str, None] = 'fff2f7290c6d'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    # Nullable: turns saved before this change, and turns that went well, have no failure reason
    op.add_column('turn_traces', sa.Column('failure_reason', sqlmodel.sql.sqltypes.AutoString(), nullable=True))


def downgrade() -> None:
    op.drop_column('turn_traces', 'failure_reason')
