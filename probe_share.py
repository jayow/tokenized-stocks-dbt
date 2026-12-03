"""Per chain liquidity and 24h volume for top multichain coins that have a Solana address."""
import json, sys
sys.path.insert(0, ".")
import cg

coins = {c["id"]: c for c in json.load(open("data/coins_list.json"))}
netmap = json.load(open("data/platform_to_network.json"))
mk = []
for page in (1, 2, 3, 4):
    mk += cg.get("/coins/markets", vs_currency="usd", order="market_cap_desc", per_page=250, page=page)
SKIP_CATS = ("tether", "usd-coin", "wrapped", "staked")
rows = []
for m in mk:
    c = coins.get(m["id"])
    if not c or not c["platforms"].get("solana"):
        continue
    others = {p: a for p, a in c["platforms"].items() if a and p != "solana" and p in netmap}
    if not others:
        continue
    rows.append((m, c, others))
print("top-1000 coins on Solana + another mapped chain:", len(rows))
out = []
for m, c, others in rows[:25]:
    per = {}
    for plat, addr in {"solana": c["platforms"]["solana"], **others}.items():
        net = netmap.get(plat)
        if not net:
            continue
        try:
            p = cg.get(f"/onchain/networks/{net}/tokens/{addr}/pools")
        except SystemExit:
            continue
        liq = sum(float(x["attributes"]["reserve_in_usd"] or 0) for x in p["data"])
        vol = sum(float(x["attributes"]["volume_usd"]["h24"] or 0) for x in p["data"])
        if liq or vol:
            per[net] = (liq, vol, len(p["data"]))
    tl = sum(v[0] for v in per.values()) or 1
    tv = sum(v[1] for v in per.values()) or 1
    s = per.get("solana", (0, 0, 0))
    out.append({"id": m["id"], "sym": m["symbol"], "per": per})
    print(f"{m['symbol'].upper():8s} chains={len(per):2d} SOL liq share={s[0]/tl:5.1%} SOL vol share={s[1]/tv:5.1%}  top={max(per, key=lambda k: per[k][1]) if per else '-'}")
json.dump(out, open("data/share_probe.json", "w"))
