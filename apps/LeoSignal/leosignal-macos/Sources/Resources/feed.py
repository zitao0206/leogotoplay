"""One snapshot, Shanghai local time. stdout is reserved for the client."""
import json
import re
import signal
import contextlib
import sys
import datetime as dt

def timeout(*_):
    raise TimeoutError("行情采集超过 110 秒，请检查网络或稍后重试")


signal.signal(signal.SIGALRM, timeout)
signal.alarm(110)


def snapshot():
    # Same AKShare/Sina feed, but reuse the connection across all pages.
    from akshare.stock.cons import (zh_sina_a_stock_count_url, zh_sina_a_stock_url,
                                    zh_sina_a_stock_payload)
    from akshare.utils import http, jsonish
    from akshare.exceptions import DataParsingError

    from requests.adapters import HTTPAdapter
    from urllib3.util.retry import Retry

    with http.Session() as session:
        # Retry a single transport failure, never retry a rate-limit response.
        retry = Retry(total=1, connect=1, read=1, status=0, respect_retry_after_header=False)
        session.mount("https://", HTTPAdapter(max_retries=retry))
        response = session.get(zh_sina_a_stock_count_url.replace("http:", "https:"), timeout=10)
        response.raise_for_status()
        match = re.fullmatch(r'[" ]*(\d+)[" ]*', response.text.strip())
        if not match:
            raise RuntimeError("新浪未返回有效的股票总数")
        count = int(match.group(1))
        size = int(zh_sina_a_stock_payload["num"])
        records = []
        for page in range(1, (count + size - 1) // size + 1):
            params = dict(zh_sina_a_stock_payload, page=page)
            for attempt in range(2):
                response = session.get(zh_sina_a_stock_url.replace("http:", "https:"), params=params, timeout=10)
                response.raise_for_status()
                try:
                    batch = jsonish.loads(response.text)
                except DataParsingError:
                    batch = None
                if isinstance(batch, list) and len(batch) == min(size, count - len(records)):
                    break
                if attempt or response.text.lstrip().startswith("<"):
                    raise RuntimeError(f"新浪第 {page} 页行情不完整，请稍后重试")
            records.extend(batch)
    if len(records) != count:
        raise RuntimeError("新浪行情分页不完整")
    fields = ["trade", "settlement", "volume", "amount", "open"]
    data = pd.DataFrame(records)[["symbol", *fields]]
    data[fields] = data[fields].apply(pd.to_numeric)
    data.columns = ["代码", "最新价", "昨收", "成交量", "成交额", "今开"]
    return data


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
    try:
        data = snapshot()
    except (TimeoutError, OSError) as exc:
        raise RuntimeError("新浪行情连接异常，本次未写入，请检查网络或代理后重试") from exc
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
