import json,sys,time,urllib.request
def get(u):
    r=urllib.request.Request(u,headers={'Accept':'application/json','User-Agent':'probe'})
    return json.load(urllib.request.urlopen(r))
netmap={'solana':'solana','ethereum':'eth','base':'base','arbitrum-one':'arbitrum','binance-smart-chain':'bsc','polygon-pos':'polygon_pos'}
for coin in sys.argv[1:]:
    d=get(f'https://api.coingecko.com/api/v3/coins/{coin}?localization=false&tickers=false&market_data=false&community_data=false&developer_data=false')
    print('==',coin)
    for plat,addr in d['platforms'].items():
        if plat not in netmap or not addr: continue
        time.sleep(2.5)
        p=get(f'https://api.geckoterminal.com/api/v2/networks/{netmap[plat]}/tokens/{addr}/pools?page=1')
        liq=sum(float(x['attributes']['reserve_in_usd'] or 0) for x in p['data'])
        vol=sum(float(x['attributes']['volume_usd']['h24'] or 0) for x in p['data'])
        top=p['data'][0]['attributes'] if p['data'] else None
        print(f"  {plat:20s} pools={len(p['data']):3d} liq=${liq:,.0f} vol24h=${vol:,.0f} top={top and top['name']} created={top and top['pool_created_at'][:10]}")
