"""hypothesis の設定。cam は1回走らせるたびに bash と jq を起動するので、例の数を絞り、時間の上限を外す。

プロファイル:
  default   ふだんの実行（各試験 25 例）
  thorough  時間をかけて探す（各試験 200 例）。HYPOTHESIS_PROFILE=thorough で選ぶ
"""

import os

from hypothesis import HealthCheck, settings

_common = dict(deadline=None, suppress_health_check=[HealthCheck.too_slow, HealthCheck.data_too_large],
               print_blob=True, derandomize=False)
settings.register_profile("default", max_examples=25, **_common)
settings.register_profile("thorough", max_examples=200, **_common)
settings.load_profile(os.environ.get("HYPOTHESIS_PROFILE", "default"))
