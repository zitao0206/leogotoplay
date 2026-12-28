"""One snapshot, Shanghai local time. stdout is reserved for the client."""
import json
import contextlib
import sys
import datetime as dt

with contextlib.redirect_stdout(sys.stderr):
    import akshare as ak
    import pandas as pd

    now = dt.datetime.now(dt.timezone(dt.timedelta(hours=8)))
    day = now.date()
    calendar = ak.calendar_trade_date_hist_sina()
    if day not in set(pd.to_datetime(calendar.trade_date).dt.date):
        raise RuntimeError("非交易日或交易日历未覆盖当前日期")
    if now.hour * 60 + now.minute < 570:
        raise RuntimeError("尚未开盘")
    data = ak.stock_zh_a_spot_sina()
    if len(data) < 4000 or data["代码"].duplicated().any():
        raise RuntimeError("全市场行情不完整")
    rows = []
    for code, price, prev, volume, amount, opening in data[
        ["代码", "最新价", "昨收", "成交量", "成交额", "今开"]
    ].dropna().itertuples(index=False, name=None):
        if min(price, prev, volume) > 0:
            rows.append([int(str(code)[-6:]), round(price*10000), round(prev*10000),
                         int(volume), round(amount*100), round(opening*10000)])
    if len(rows) < 4000:
        raise RuntimeError("有效样本不足")
print("\n" + json.dumps(rows))
