# LeoSignal
macOS 14+，用 LeoSignal.xcworkspace 打开。新检出时在仓库根目录运行
`python3 scripts/generate_xcodeproj.py --signal-only` 生成远程 GRDB 7.5.0 引用，若已解压到 apps/LeoSignal/GRDB.swift-7.5.0 则优先本地包。

在 apps/LeoSignal 下运行
`python3 -m venv .venv && .venv/bin/python -m pip install akshare==1.20.97`。
设置中可调整 Python 路径。模拟数据与正式数据库隔离。

上海时间。新浪分批快照用完成时间归档，午休归 11:30，收盘后归 15:00。手动收盘同步才能确保当天有日线。分钟视图按时段取最后一笔可用快照，缺失时不插值。当日可用「补采分时」从新浪补齐已结束的五分钟行情。仅手动或每 1、5 分钟同步时，成功同步后最多每 15 分钟检查一次，缺两个及以上五分钟周期会在后台补采。每 10、30 分钟同步时需手动补采。补采使用当日最新快照的股票池和昨收，逐股取五分钟收盘价，仅写入覆盖率达到 99% 且本地缺失的时点。补采记录标为 sina5m，不填充未知的累计成交量和成交额。
quotes.code 为六位证券代码数值，price/previous 为万分之一元，shares 为股，cents 为分。无成交、无有效现价或昨收不计入分母。
