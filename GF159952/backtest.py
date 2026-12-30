import pandas as p,numpy as n,pathlib
out=pathlib.Path(__file__).resolve().parent
x=p.read_csv(out/'hist.csv',index_col=0);c=x.c
atr=x.ATR/c
x.loc[x.amount<=0,"amount"]=n.nan
F=p.concat([(c/x.MA20-1)/.05,(c/x.MA60-1)/.1,x.RSI/15,x.DIF/c/.025,n.log(x.amount/x.amount.rolling(20).mean()),n.log(x.volume/x.volume.rolling(20).mean()),(c/x.h.rolling(60).max()-1)/.1,atr/.015],axis=1)
dist=((F-F.iloc[-1])**2).sum(axis=1,min_count=8)**.5
sig=dist<=dist.shift().expanding(min_periods=250).quantile(.10)
C=c.values;O=x.o.values;N=len(c);dates=x.index;fee=.0005
print('sig',sig.iloc[-1]);results=[];allrows=[];strats=[]
def dd(path):
 a=n.r_[1,path];return min(a/n.maximum.accumulate(a))-1
for h in [1,3,5,10,20,30,60,120]:
 pop=[i for i in range(N-h) if dates[i]>='2019']
 raw=[i for i in pop if sig.iloc[i]];ids=[]
 for i in raw:
  if not ids or i-ids[-1]>=max(h,20):ids.append(i)
 returns=[];draw=[]
 for i in ids:
  path=C[i+1:i+h+1]/O[i+1]*(1-fee)/(1+fee);r=path[-1]-1;returns.append(r);draw.append(dd(path))
  trend=C[i]/x.MA250.iloc[i]-1
  allrows.append([h,dates[i],r,draw[-1],('牛' if trend>.05 else '熊' if trend<-.05 else '震荡')])
  if h==20:
   for st in 'ABCE':
    units=0;cash=1;curve=[];usage=[];steps=0
    for j in range(1,21):
     m=i+j
     if st=='A' and j==1 or st=='B' and j in [1,5,9,13,17] or st=='C' and steps<5 and C[m-1]<=C[i]*(1-.03*steps) or st=='E' and not steps and C[m-1]>x.MA20.iloc[m-1] and C[m-2]>x.MA20.iloc[m-2]:
      buy=min(cash,.2 if st in 'BC' else 1);units+=buy/(O[m]*(1+fee));cash-=buy;steps+=1
     curve.append(cash+units*C[m]*(1-fee));usage.append(1-cash)
    strats.append([st,curve[-1]-1,dd(curve),n.mean(usage)])
 a=n.array(returns);b=C[n.array(pop)+h]/O[n.array(pop)+1]*(1-fee)/(1+fee)-1
 u=(a>0).mean();k=len(a);f=1.96;mid=(u+f*f/2/k)/(1+f*f/k);e=f*n.sqrt(u*(1-u)/k+f*f/4/k**2)/(1+f*f/k)
 results.append([h,len(raw),k,u,mid-e,mid+e,a.mean(),n.median(a),n.mean(draw),a.min(),(a>.03).mean(),(a>.05).mean(),(a<-.03).mean(),(a<-.05).mean(),-a[a>0].mean()/a[a<0].mean(),(b>0).mean(),b.mean()])
 if h in [5,10,20]:
  low=n.array([min(C[i+1:i+h+1])/C[i]-1 for i in ids]);print(h,'low',n.median(low),n.quantile(low,.1),'events',sum(low<-.03),sum(low>=1/1.03-1),sum(min(C[i+1:i+h+1])<min(C[i-19:i+1]) for i in ids),sum(max(C[i+1:i+h+1])>C[i]*1.05 for i in ids))
for name,rows,cols in [('stats',results,'日 原始 独立 胜率 下限 上限 净收益 中位 回撤 最差 涨3 涨5 跌3 跌5 盈亏比 随机胜率 随机均值'),('signals',allrows,'h date ret dd regime'),('strategies',strats,'st ret dd use')]:
 df=p.DataFrame(rows,columns=cols.split());df.to_csv(out/(name+'.csv'),index=False,encoding='utf-8-sig')
 if name=='stats':print(df.round(4).to_string(index=False))
 else:
  df['win']=df.ret>0
  if name=='signals':
   df['late']=df.date>='2024';print(df[df.h.isin([20,60])].groupby(['h','late']).win.agg(['size','mean']));print(df[df.h.isin([20,60])].groupby(['h','regime']).win.agg(['size','mean']))
  else:print(df.groupby('st').mean())
z=p.read_csv(out/'signals.csv')
for h in (20,60):
 sub=z[(z.h==h)&(z.regime=='熊')]
 print(h,sub.ret.mean(),sub.dd.mean(),sub.ret.min(),sub.ret.median())
