"""Recover missing 5-minute bars from Sina. Run with the LeoSignal venv."""
import concurrent.futures as futures
from collections import Counter
import datetime as dt
import json
import sqlite3
import threading
import sys
import time
from pathlib import Path
from decimal import Decimal
import requests

db = Path.home() / 'Library/Application Support/LeoSignal/market.sqlite'
now = dt.datetime.now(dt.timezone(dt.timedelta(hours=8)))
day = int(now.strftime('%Y%m%d')) * 10000
read = sqlite3.connect(db.as_uri() + '?mode=ro', uri=True)
latest = read.execute('select max(stamp) from quotes where stamp between ? and ? and source=?',
                      (day+930, day+1500, 'akshare')).fetchone()[0]
if not latest:
    sys.exit('请先同步今日实时行情')
stocks = read.execute('select code,previous,shares from quotes where stamp=?', (latest,)).fetchall()
existing = {row[0] for row in read.execute('select distinct stamp from quotes where stamp>=?', (day,))}
targets = {day + m//60*100 + m%60 for start in (570,780) for m in range(start+5,start+121,5)}
# Wait until the five-minute bar is closed, including the lunch and closing auctions.
targets = {t for t in targets if t < day + int(now.strftime('%H%M'))} - existing
# Auto recovery is for gaps, not for replacing slightly delayed live samples.
if '--auto' in sys.argv:
    def minutes(t):
        return (t % 10000) // 100 * 60 + t % 100
    occupied = {minutes(t) // 5 for t in existing if t // 10000 == day // 10000 and t % 10000 != 1300}
    targets = {t for t in targets if minutes(t) // 5 not in occupied}
    if len(targets) < 2 and now.hour < 15:
        sys.exit(0)
if not targets:
    print('没有缺失的五分钟行情')
    sys.exit(0)
local = threading.local()
limited = threading.Event()


def fetch(stock):
    if limited.is_set():
        return []
    code, previous, shares = stock
    symbol = ('bj' if code >= 920000 else 'sh' if code >= 600000 else 'sz') + f'{code:06}'
    if not hasattr(local, 'session'):
        local.session = requests.Session()
    try:
        time.sleep(.2)
        response = local.session.get(
            'https://quotes.sina.cn/cn/api/jsonp_v2.php/var%20_data=/CN_MarketDataService.getKLineData',
            params=dict(symbol=symbol, scale=5, ma='no', datalen=48), timeout=8)
        if response.status_code in (403, 429):
            limited.set()
        response.raise_for_status()
        bars = json.loads(response.text.split('(', 1)[1].split(')')[0])
        prices = {}
        volume = 0
        for bar in bars:
            stamp = int(dt.datetime.strptime(bar['day'], '%Y-%m-%d %H:%M:%S').strftime('%Y%m%d%H%M'))
            if stamp // 10000 == day // 10000:
                prices[stamp] = int(Decimal(bar['close']) * 10000)
                volume += int(bar['volume'])
        # Only a complete volume reconciliation can establish an idle interval.
        verified = latest == day + 1500 and shares and shares == volume
        rows = []
        for stamp in targets:
            source = 'sina5m'
            price = prices.get(stamp)
            if price is None and verified:
                prior = max((t for t in prices if t < stamp), default=None)
                price = prices.get(prior)
                source = 'sina5m-no-trade'
            if price and price > 0 and previous > 0:
                rows.append((stamp, code, price, previous, source))
        return rows
    except (requests.RequestException, ValueError, KeyError, IndexError, TypeError, ArithmeticError):
        return []


records = []
with futures.ThreadPoolExecutor(8) as pool:
    for i in range(0,len(stocks),200):
        batch = list(pool.map(fetch,stocks[i:i+200]))

        if limited.is_set():
            sys.exit("新浪暂时限制访问，补采已停止")
        if not any(batch) and len(batch) == 200:
            raise SystemExit('接口未返回有效数据')
        records.extend(row for rows in batch for row in rows)
counts = Counter(row[0] for row in records)
complete = {t for t in targets if counts[t] >= len(stocks)*.99}

if complete:
    with sqlite3.connect(db,timeout=15) as write:
        write.execute('BEGIN IMMEDIATE')
        complete -= {row[0] for row in write.execute('select distinct stamp from quotes where stamp>=?',(day,))}
        write.executemany("insert into quotes(stamp,code,price,previous,source) values(?,?,?,?,?)",
                          (r for r in records if r[0] in complete))
    print(f'补入 {len(complete)} 个五分钟时点，样本不足 {sum(counts[t] < len(stocks)*.99 for t in targets)} 个')
else:
    sys.exit('五分钟历史行情覆盖不足 99%，未写入，请稍后重试')
