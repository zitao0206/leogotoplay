"""Recover missing 5-minute bars from Sina. Run with the LeoSignal venv."""
import concurrent.futures as futures
from collections import Counter
import datetime as dt
import json
import fcntl
import sqlite3
import threading
import sys
import time
from pathlib import Path
from decimal import Decimal
import requests

db = Path.home() / 'Library/Application Support/LeoSignal/market.sqlite'
# Hold the lock until process exit, including the database commit.
lock = db.with_name('backfill.lock').open('a')
try:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit('已有补采任务正在运行')
now = dt.datetime.now(dt.timezone(dt.timedelta(hours=8)))
day = int(now.strftime('%Y%m%d')) * 10000
read = sqlite3.connect(db.as_uri() + '?mode=ro', uri=True)
latest = read.execute('select max(stamp) from quotes where stamp between ? and ? and source=?',
                      (day+930, day+1500, 'akshare')).fetchone()[0]
if not latest:
    sys.exit('请先同步今日实时行情')
stocks = read.execute('select code,previous,shares from quotes where stamp=?', (latest,)).fetchall()
# Keep high-coverage intraday samples provisional until close reconciliation.
partial = {row[0] for row in read.execute("select distinct stamp from quotes where stamp>=? and source='sina-partial'", (day,))}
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
    if len(targets) == 1 and now.hour < 15 and minutes(day + int(now.strftime("%H%M"))) - minutes(max(targets)) < 10:
        sys.exit(0)
if latest == day + 1500:
    targets.update(partial)
if not targets:
    print('没有缺失的五分钟行情')
    sys.exit(0)
local = threading.local()
limited = threading.Event()


def fetch(stock, scale=5):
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
            params=dict(symbol=symbol, scale=scale, ma='no', datalen=48 if scale == 5 else 240), timeout=8)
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
            source = 'sina5m' if scale == 5 else 'sina1m-close'
            price = prices.get(stamp)
            if price is None and verified and scale == 5:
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
# Retry only missing symbols. A minute bar ending exactly on the
# five-minute boundary has the same close. Never interpolate across gaps.
missing = {t for t in targets if counts[t] < len(stocks)*.99}
if missing:
    seen = {(r[0], r[1]) for r in records}
    retry = [stock for stock in stocks if any((t, stock[0]) not in seen for t in missing)]
    with futures.ThreadPoolExecutor(4) as pool:
        for batch in pool.map(lambda stock: fetch(stock, 1), retry):
            for row in batch:
                if row[0] in missing and row[:2] not in seen:
                    records.append(row)
                    seen.add(row[:2])
                    counts[row[0]] += 1
complete = {t for t in targets if counts[t] >= len(stocks)*.99}

provisional = {t for t in targets - complete - partial if counts[t] >= len(stocks)*.98 and t != day+1500}
if complete or provisional:
    with sqlite3.connect(db,timeout=15) as write:
        write.execute('BEGIN IMMEDIATE')
        for stamp in complete & partial:
            write.execute("delete from quotes where stamp=? and source='sina-partial'", (stamp,))
        complete |= provisional
        complete -= {row[0] for row in write.execute('select distinct stamp from quotes where stamp>=?',(day,))}
        write.executemany("insert into quotes(stamp,code,price,previous,source) values(?,?,?,?,?)",
                          (r if r[0] not in provisional else (*r[:4], 'sina-partial') for r in records if r[0] in complete))
    print(f'补入 {len(complete)} 个五分钟时点，暂估 {len(provisional)} 个，缺失 {sum(counts[t] < len(stocks)*.98 for t in targets)} 个')
else:
    sys.exit('五分钟历史行情未达到补采覆盖要求，未写入，请稍后重试')
