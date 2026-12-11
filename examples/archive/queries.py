#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Generate a standalone, offline Chinese replay of real archive CLI runs."""
import json
import math
from pathlib import Path
import struct
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from test_archive_file_cli import command

WIDTH, HEIGHT, TILE, NEAR = 96, 64, 16, 3
FRAMES = [0, 1, 2, 3]
ORDER = [3, 1]
SPEC = dict(width=WIDTH, height=HEIGHT, channels=1, bits=12, maximum=4095,
            near=NEAR, nodata=65535, tile_width=TILE, tile_height=TILE)


def rect(x, y, width, height):
    return dict(x=x, y=y, width=width, height=height)


WINDOWS = [rect(12, 11, 31, 23), rect(33, 24, 27, 20), rect(82, 9, 12, 29)]
WHOLE = rect(0, 0, WIDTH, HEIGHT)
SUBSET = rect(16, 16, 64, 32)


def save(path, data):
    path.write_text(json.dumps(data), encoding="utf-8")
    return path


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def synthesize(directory):
    frames, inputs = [], []
    for f in FRAMES:
        values, valid = [], []
        for y in range(HEIGHT):
            for x in range(WIDTH):
                a = ((x - 26 - f * 11) / 18) ** 2 + ((y - 30 + f * 3) / 14) ** 2
                b = ((x - 64 + f * 3) / 15) ** 2 + ((y - 46) / 10) ** 2
                v = 430 + 2700 * math.exp(-a) + 1550 * math.exp(-b)
                v += 150 * math.sin(x * .21 + y * .06 - f * .7 + math.sin(.22 * y))
                present = not (x < 16 and y < 16 or x < 18 and y >= 48 and f != 2
                               or f == 1 and 49 < x < 54 or (x * 31 + y * 47 + f) % 269 == 0)
                value = 470 if x >= 79 and y >= 48 else round(v)
                values.append(value if present else SPEC["nodata"])
                valid.append(present)
        raw, mask = directory / f"{f}.raw", directory / f"{f}.valid"
        raw.write_bytes(struct.pack(f"<{len(values)}H", *values))
        mask.write_bytes(bytes(valid))
        frames.append(dict(path=raw.name, validity=mask.name, format="u16le"))
        inputs.append([v if ok else -1 for v, ok in zip(values, valid, strict=True)])
    manifest = save(directory / "manifest.json", dict(spec=SPEC, frames=frames))
    stack = directory / "demo.mjar"
    packed = command("pack", manifest, stack)
    assert packed["success"] and packed["verified_on_write"]
    return stack, inputs, packed["codec"]


def run_batch(stack, name, queries, policy=None):
    output = stack.parent / f"{name}.jsonl"
    options = queries if policy is None else dict(queries=queries, policy=policy)
    report = command("batch" if policy is None else "ranges", stack,
                     save(output.with_suffix(".json"), options), output)
    rows = [json.loads(line) for line in output.read_text(encoding="utf-8").splitlines()]
    assert report["success"] and len(rows) == len(queries)
    for row, q in zip(rows, queries, strict=True):
        assert row["frame"] == q["frame"] and all(row[k] == v for k, v in q["region"].items())
    return report, rows


def decoded(row):
    assert all(ok or v == SPEC["nodata"] for v, ok in zip(row["values"], row["valid"], strict=True))
    return [v if ok else -1 for v, ok in zip(row["values"], row["valid"], strict=True)]


def cut(frame, region):
    return [frame[y * WIDTH + x] for y in range(region["y"], region["y"] + region["height"])
            for x in range(region["x"], region["x"] + region["width"])]


def measure_ranges(stack, frames):
    queries = [dict(frame=f, region=r) for f in FRAMES for r in WINDOWS]
    results = []
    for name, policy in [("separate", None), ("adjacent", {}),
                         ("bounded", dict(max_gap_bytes=1024, max_overread_bytes=4096))]:
        report, rows = run_batch(stack, name, queries, policy)
        if policy is None:
            reference = rows
        assert rows == reference
        for row, q in zip(rows, queries, strict=True):
            assert decoded(row) == cut(frames[q["frame"]], q["region"])
        cost, opening = report["stats"], report["open_stats"]
        calls = report["host_reads"] - opening["range_reads"]
        moved = int(report["host_read_bytes"]) - int(opening["compressed_bytes"])
        over = moved - int(cost["compressed_bytes"])
        if policy is None:
            assert calls == cost["range_reads"] and over == 0
        else:
            plan = report["plan"]
            assert calls == len(plan["ranges"]) and moved == sum(r["length"] for r in plan["ranges"])
            assert moved == int(plan["fetched_bytes"]) and over == int(plan["overread_bytes"])
            assert 0 <= over <= policy.get("max_overread_bytes", 0)
        results.append(dict(calls=calls, moved=moved, decoded=cost["tiles_decoded"],
                            selected=cost["tiles_selected"], over=over))
    assert results[0]["calls"] > results[1]["calls"] > results[2]["calls"]
    return results


def measure_temporal(stack, frames, inputs):
    output = stack.parent / "observations.json"
    command("temporal", stack, save(stack.parent / "time.json", dict(frames=FRAMES, region=WHOLE)), output)
    observations = read(output)
    records = []
    for i, change in enumerate(observations["changes"]):
        ids = [f for f in FRAMES if frames[f][i] >= 0]
        n = len(ids)
        first, last = (ids[0], ids[-1]) if n else (-1, -1)
        assert (observations["counts"][i], observations["first_frames"][i],
                observations["last_frames"][i]) == (n, first, last)
        if n < 2:
            assert change is None
            records.append([n, first, last])
            continue
        a, b = frames[first][i], frames[last][i]
        lower = max(0, b - NEAR) - min(SPEC["maximum"], a + NEAR)
        upper = min(SPEC["maximum"], b + NEAR) - max(0, a - NEAR)
        assert change == dict(lower=lower, upper=upper, delta=b - a)
        assert lower <= inputs[last][i] - inputs[first][i] <= upper
        records.append([n, first, last, change["delta"], change["lower"], change["upper"]])
    assert len(records) == WIDTH * HEIGHT
    assert records[27 * WIDTH + 58][4] > 0
    assert records[56 * WIDTH + 87][4] <= 0 <= records[56 * WIDTH + 87][5]
    assert records[55 * WIDTH + 8][0] == 1 and records[8 * WIDTH + 8][0] == 0
    return records


def measure_subset(stack, frames):
    new = stack.parent / "subset.mjar"
    options = save(stack.parent / "copy.json", dict(frames=ORDER, region=SUBSET))
    report = command("subset", stack, options, new)
    assert report["reencoded"] is False and report["stats"]["tiles_decoded"] == 0
    assert report["frames"] == ORDER and int(report["host_written_bytes"]) == new.stat().st_size

    def payloads(path):
        data = path.read_bytes()
        result = {}
        for e in command("inspect", path)["entries"]:
            start = int(e["offset"])
            split = start + e["jls_length"]
            result[e["frame"], e["x"], e["y"]] = (
                data[start:split], data[split:split + e["mask_length"]], e["mask_kind"])
        return result

    src, dst = payloads(stack), payloads(new)
    for (f, x, y), payload in dst.items():
        assert payload == src[ORDER[f], x + SUBSET["x"], y + SUBSET["y"]]
    assert command("verify", new)["success"]
    _, rows = run_batch(new, "copied", [dict(frame=i, region=dict(SUBSET, x=0, y=0))
                                         for i in range(len(ORDER))])
    for row, f in zip(rows, ORDER, strict=True):
        assert decoded(row) == cut(frames[f], SUBSET)
    return dict(order=ORDER, area=SUBSET, tiles=len(dst), bytes=new.stat().st_size,
                payload=int(report["stats"]["compressed_bytes"]), source=stack.stat().st_size)


def evidence():
    """Extract only scalar results from the checked-in reports, never source imagery."""
    result = {}
    for key, name in (("public", "PUBLIC_QUERIES"), ("http", "ARCHIVE_HTTP")):
        path = ROOT / f"docs/{name}.json"
        if not path.is_file():
            continue
        report = read(path)
        assert report["result"] == "PASS", path
        if key == "public":
            r = report["ranges"]
            result[key] = dict(queries=r["queries"], before=r["batch_host_reads"], after=r["ranges_host_reads"],
                               checks=report["temporal"]["source_bounds_checked"],
                               copies=report["subset"]["identical_tile_payloads"], credit=report["credit"])
        else:
            result[key] = {k: int(report[k]) for k in (
                "http_gets", "http_bytes", "archive_bytes", "open_gets", "payload_gets", "queries")}
            assert result[key]["http_gets"] == result[key]["open_gets"] + result[key]["payload_gets"]
    return result


def measure(directory):
    stack, inputs, codec = synthesize(directory)
    _, rows = run_batch(stack, "whole", [dict(frame=f, region=WHOLE) for f in FRAMES])
    frames = [decoded(row) for row in rows]
    for src, dst in zip(inputs, frames, strict=True):
        assert len(dst) == WIDTH * HEIGHT
        for a, b in zip(src, dst, strict=True):
            assert (a < 0) == (b < 0) and abs(a - b) <= NEAR
    return dict(frames=frames, inputs=inputs, codec=codec, windows=WINDOWS,
                modes=measure_ranges(stack, frames), time=measure_temporal(stack, frames, inputs),
                subset=measure_subset(stack, frames), evidence=evidence())


def main():
    if not __debug__:
        raise RuntimeError("Run without -O so all cross-checks are enforced")
    work = ROOT / "work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="archive-demo-", dir=work) as tmp:
        data = measure(Path(tmp))
    dest = ROOT / "out/MoonJLS-Archive-0.6.0-demo.html"
    dest.parent.mkdir(exist_ok=True)
    payload = json.dumps(data, separators=(",", ":")).replace("<", r"\u003c")
    dest.write_text(PAGE.replace("__DATA__", payload), encoding="utf-8")
    print("PASS: 12 windows x 3 policies, 6144 time series, 2 reordered frames")
    print(data["modes"], data["subset"], list(data["evidence"]))
    print(dest)


PAGE = r"""<!doctype html>
<!-- SPDX-License-Identifier: BSD-3-Clause -->
<html lang="zh-CN"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'">
<title>MoonJLS Archive · 多帧查询实测</title>
<style>
*{box-sizing:border-box}
body{margin:0;color:#172d37;background:#f3f6f5;font:15px/1.6 system-ui,"Microsoft YaHei",sans-serif;font-variant-numeric:tabular-nums}
main{max-width:1150px;padding:20px 28px 30px;margin:auto}
header,nav,.line,.controls,.frames,.key,.probes,.brand{display:flex;align-items:center;flex-wrap:wrap;gap:8px}
header,.line,.controls{justify-content:space-between}
header{border-bottom:1px solid #d4dfdd;padding:0 0 16px}.brand{font-weight:700;font-size:19px;letter-spacing:-.6px}
.brand span{color:#287d73;font-size:14px;letter-spacing:0}.mark{width:22px;height:22px;display:grid;grid-template-columns:1fr 1fr;gap:3px;margin-right:3px;transform:rotate(-8deg)}
.mark i{background:#087568;border-radius:2px}.mark i:nth-child(2){background:#e8ad48}
small,footer,.muted{color:#576e75;font-size:13px}.label{font:600 12px/1.4 ui-monospace,monospace;letter-spacing:1.1px;color:#146e64}
button{cursor:pointer;border:none;border-radius:7px;background:transparent;color:inherit;padding:7px 13px;font:inherit}
button:hover{background:#e3efed}button:focus-visible,canvas:focus-visible{outline:3px solid #d6842b;outline-offset:2px}
nav{font-size:14px;font-weight:550;gap:4px}nav button[aria-pressed=true],.frames button[aria-pressed=true]{background:#164e48;color:white}
h1{font-size:clamp(25px,3vw,34px);line-height:1.35;letter-spacing:-1px;margin:23px 0 6px}
h2{font-size:17px;margin:0;letter-spacing:-.35px}p{margin:5px 0 16px}
article{display:grid;grid-template-columns:1.54fr 1fr;gap:16px}
section{background:white;padding:20px;border:1px solid #d9e2e0;border-radius:14px;min-width:0}
.frames button{padding:3px 10px;font-size:14px}.frames{gap:4px}.frames small{margin-right:5px}
canvas{display:block;width:100%;height:auto;background:#0e2537;border-radius:6px}
#image{margin:14px 0;cursor:crosshair;touch-action:manipulation}
.key{gap:12px;color:#456068;font-size:12px}.key i{display:inline-block;width:11px;height:10px;border:1px solid #a2b6b6;margin-right:6px}
.key i.grad{width:72px;border:0;border-radius:3px;background:linear-gradient(90deg,#152d55,#0b7691,#18af9c,#d9df81,#ffad4d)}
#lead{color:#526a73}#caption{margin:10px 0 0;min-height:23px}
.hero{font-size:33px;line-height:1.3;font-weight:650;letter-spacing:-1px;color:#075e54;margin:13px 0 4px}
#strategies{margin:14px 0 12px;display:grid;gap:6px}
#strategies button{display:grid;text-align:left;grid-template-columns:auto 1fr auto;align-items:center;gap:12px;border:1px solid #dfe7e4;padding:10px 12px;font-size:14px}
#strategies button[aria-pressed=true],.probes button[aria-pressed=true],#outputs button[aria-pressed=true]{background:#eff9f5;border-color:#268674;color:#075e54}
.track{height:8px;background:#e3ebe9;border-radius:3px}.track i{display:block;height:100%;border-radius:3px;background:#83a6a2}
button[aria-pressed=true] .track i{background:#108775}
.metrics{display:grid;grid-template-columns:1fr 1fr;gap:10px 5px;margin:13px 0}
.metrics div{display:grid}.metrics b{font-size:21px;font-weight:620;line-height:1.45}
.note{border-top:1px solid #e2e9e6;padding-top:12px;margin:12px 0 0;font-size:14px;color:#36545a}
[hidden]{display:none!important}.probes{gap:6px;margin:12px 0 9px}.probes button{padding:4px 10px;border:1px solid #dbe4e1;font-size:13px}
#series{display:grid;grid-template-columns:repeat(4,1fr);gap:6px;margin:14px 0 8px}
#series button{display:grid;background:#f3f7f6;padding:7px 2px;min-width:0;border:1px solid transparent}
#series button[aria-pressed=true]{border-color:#218675;background:#e8f7f1}
#series b{font-size:18px}#series small{font-size:12px}
#outputs{display:grid;grid-template-columns:1fr 1fr;gap:10px;margin:16px 0}
#outputs button{border:1px solid #dfe7e4;padding:10px;font-size:13px}#outputs canvas{margin-bottom:7px}
aside{display:grid;grid-template-columns:1fr 1fr;gap:22px;padding:18px 0;border-bottom:1px solid #d4dfdd}
aside b{font-size:14px}aside p{margin:3px 0;font-size:13px;color:#456068}
footer{margin-top:13px;overflow-wrap:anywhere}code{font-size:12px;color:#2c595c}
@media(max-width:800px){main{padding:14px}header{padding-bottom:10px}article,aside{grid-template-columns:1fr;gap:12px}
section{padding:15px}nav button{padding:6px 10px}h1{margin-top:16px}body{font-size:14px}.hero{font-size:28px}
.key{gap:7px}.frames button{padding:4px 8px}.controls h2{font-size:16px}#caption{min-height:0}}
</style></head>
<body><main>
<header><div class="brand"><div class="mark" aria-hidden="true"><i></i><i></i><i></i><i></i></div>MoonJLS Archive <span>0.6.0</span></div>
<nav aria-label="查看实测场景"><button>合并读取</button><button>时序取点</button><button>子集直拷</button></nav></header>
<h1 id="title"></h1><p id="lead"></p>
<article>
<section>
<div class="controls"><h2>重建帧 <small>96 × 64</small></h2><div class="frames" id="frames"><small>源帧</small></div></div>
<canvas id="image" width="960" height="640" tabindex="0" aria-label="重建灰度热图。点击或用方向键选取像素，查看四帧变化。"></canvas>
<div class="key"><span>0　<i class="grad"></i>4,095</span><span><i style="background:#091827"></i>缺失</span><span id="legend"></span></div>
<div id="caption" class="muted"></div>
</section>
<section aria-live="polite">
<div id="range"><div class="label">01 / RANGE</div><div class="hero" id="saving"></div>
<small>对同一批窗口，比较载荷读取次数</small><div id="strategies"></div>
<div class="metrics" id="cost"></div><p class="note" id="explain"></p></div>
<div id="temporal" hidden><div class="line"><div class="label">02 / TEMPORAL</div><small id="point"></small></div>
<div class="hero" id="verdict"></div><small id="observed"></small><div id="series"></div>
<div class="muted">每格依次显示帧号、重建值和输入值。</div>
<div class="metrics" id="interval"></div><div class="probes" id="probes"></div><p class="note" id="reason"></p></div>
<div id="subset" hidden><div class="label">03 / SUBSET</div>
<div class="hero" id="copies"></div><small>点击输出缩略图，在左图定位对应源帧。</small>
<div id="outputs"></div><div class="metrics" id="sizes"></div>
<p class="note">按瓦片边界截取，复制 JPEG-LS 数据和掩码，再重建索引。生成后逐块核对字节，并重新解码子档，比对重建值和有效性。</p></div>
</section>
</article>
<aside id="proof" aria-label="独立验证记录"></aside>
<footer>离线实测回放 · 画面使用程序合成的四帧 12 位灰度数据，瓦片 16 × 16，NEAR = 3。颜色和边框仅作示意。数据由真实 CLI 生成，页面切换不发起请求。<br>
编解码依赖 <code id="codec"></code>　·　复现命令 <code>python examples/archive/queries.py</code><div id="credit"></div></footer>
</main>
<script>
"use strict";
const d=__DATA__, $=id=>document.getElementById(id), fmt=n=>n.toLocaleString("en-US");
const title=["相同的 12 个窗口，能少读多少次？","这个像素的变化能确定吗？","只保留两帧，需要重新压缩吗？"];
const lead=["每帧取 A、B、C 三个窗口。三种策略返回的像素和有效性逐项一致。右侧累计四帧开销，均扣除打开归档的读取。",
"点击任意像素，比较四帧的有效观测。时序查询覆盖整幅图，计算首末有效观测之间的变化。",
"取源帧 3 和 1 的相同区域，按此顺序写入新归档。金框内的瓦片可以直接复用。"];
const modes=["逐区读取","邻接合并","允许跨隙"], probes=[["上升",58,27],["不确定",87,56],["仅一次",8,55],["全缺失",8,8]];
let tab=0,frame=0,mode=1,x=58,y=27;
const set=(id,value)=>{$(id).textContent=value};
function button(parent,label,fn,chosen){
 const b=document.createElement("button");b.textContent=label;b.onclick=fn;
 b.setAttribute("aria-pressed",String(chosen));parent.append(b);return b;
}
function metrics(id,rows){
 $(id).replaceChildren(...rows.map(([label,value])=>{
   const div=document.createElement("div"),small=document.createElement("small"),b=document.createElement("b");
   small.textContent=label;b.textContent=value;div.append(small,b);return div;
 }));
}
const colors=[[21,45,85],[11,118,145],[24,175,156],[217,223,129],[255,173,77]];
const palette=Array.from({length:4096},(_,i)=>{
 const n=i/1024,j=Math.floor(n);
 return "rgb("+colors[j].map((v,k)=>Math.round(v+(colors[j+1][k]-v)*(n-j))).join(",")+")";
});
function paint(canvas,f,area,scale){
 const c=canvas.getContext("2d");
 for(let yy=0;yy<area.height;yy++)for(let xx=0;xx<area.width;xx++){
   const v=d.frames[f][(yy+area.y)*96+xx+area.x];
   c.fillStyle=v<0?"#091827":palette[v];c.fillRect(xx*scale,yy*scale,scale,scale);
 }
 return c;
}
function draw(){
 const c=paint($("image"),frame,{x:0,y:0,width:96,height:64},10);
 const windows=tab===0?d.windows:tab===2?[d.subset.area]:[];
 for(let v=0;v<64;v+=16)for(let u=0;u<96;u+=16){
   const hits=windows.filter(r=>u<r.x+r.width&&u+16>r.x&&v<r.y+r.height&&v+16>r.y).length;
   if(!hits&&tab!==1){c.fillStyle="rgba(3,15,29,.60)";c.fillRect(u*10,v*10,160,160)}
   if(hits>1&&mode===0){c.fillStyle="rgba(255,157,56,.28)";c.fillRect(u*10,v*10,160,160)}
   c.lineWidth=hits?2:1;c.strokeStyle=hits?"#80edcc":"rgba(237,250,255,.31)";
   c.strokeRect(u*10+1,v*10+1,158,158);
 }
 windows.forEach((r,i)=>{
   c.lineWidth=4;c.strokeStyle="#ffce6c";c.strokeRect(r.x*10+2,r.y*10+2,r.width*10-4,r.height*10-4);
   if(tab===0){c.fillStyle="#ffce6c";c.fillRect(r.x*10,r.y*10,35,35);c.fillStyle="#172d37";
     c.font="bold 24px system-ui";c.fillText("ABC"[i],r.x*10+8,r.y*10+26)}
 });
 if(tab===1){
   for(const [w,color] of [[7,"#112537"],[3,"#fff"]]){
     c.lineWidth=w;c.strokeStyle=color;c.beginPath();c.arc(10*x+5,10*y+5,14,0,Math.PI*2);c.stroke();
   }
 }
}
function ranges(){
 const a=d.modes[0],m=d.modes[mode];
 set("saving",mode===0?a.calls+" 次读取":"减少 "+(a.calls-m.calls)+" 次读取");
 $("strategies").replaceChildren();
 d.modes.forEach((s,i)=>{
   const b=button($("strategies"),modes[i],()=>{mode=i;render()},i===mode);
   const track=document.createElement("span"),line=document.createElement("i"),value=document.createElement("b");
   track.className="track";line.style.width=100*s.calls/a.calls+"%";track.append(line);
   value.textContent=s.calls+" 次";b.append(track,value);
 });
 metrics("cost",[["实际读取",fmt(m.moved)+" B"],["额外跨隙",fmt(m.over)+" B"],["选中瓦片次数",m.selected],["解码次数",m.decoded]]);
 set("explain",["复用同一份索引，分别读取每个窗口。A、B 覆盖的部分瓦片会重复解码，图中用浅橙色标出。",
 "A、B 共享的瓦片只解码一次。相邻载荷合成一次读取，窗口之间未选中的字节不传输。",
 "每个间隙最多 1,024 B，合计最多 4,096 B。减少请求的代价是多传输 "+fmt(m.over)+" B，间隙里的瓦片不解码。"][mode]);
}
function temporal(){
 const i=y*96+x,[n,a,b,delta,lo,hi]=d.time[i];
 set("point","x = "+x+"　y = "+y);
 set("verdict",n<2?"观测不足":lo>0?"确定上升":hi<0?"确定下降":"方向不确定");
 set("observed",n+" 次有效 · "+(4-n)+" 次缺失"+(n>=2?"　源帧 "+a+" → "+b:""));
 $("series").replaceChildren();
 d.frames.forEach((values,f)=>{
   const btn=button($("series"),"",()=>{frame=f;render()},f===frame);
   const info=document.createElement("small"),value=document.createElement("b"),raw=document.createElement("small");
   info.textContent="帧 "+f;value.textContent=values[i]<0?"缺失":values[i];
   raw.textContent=values[i]<0?"—":"原 "+d.inputs[f][i];btn.append(info,value,raw);
 });
 metrics("interval",[["重建差值",n<2?"—":delta],["输入差值可能区间",n<2?"—":"["+lo+", "+hi+"]"]]);
 $("probes").replaceChildren();
 probes.forEach(([name,u,v])=>button($("probes"),name,()=>{x=u;y=v;render()},x===u&&y===v));
 set("reason",n<2?"至少需要两次有效观测。缺失像素不会按零值参与计算。":"实际输入差值为 "+(d.inputs[b][i]-d.inputs[a][i])+"。首末重建值分别允许 ±3 的误差，并限制在 0 到 4,095 内。区间含 0 时无法确定变化方向。");
}
function subset(){
 const s=d.subset;
 set("copies",s.tiles+" 块 · 0 次重编码");$("outputs").replaceChildren();
 s.order.forEach((f,i)=>{
   const b=button($("outputs"),"",()=>{frame=f;render()},f===frame),canvas=document.createElement("canvas");
   canvas.width=256;canvas.height=128;paint(canvas,f,s.area,4);b.append(canvas,"输出 "+i+" ← 源帧 "+f);
 });
 metrics("sizes",[["原归档",fmt(s.source)+" B"],["子归档",fmt(s.bytes)+" B"],
   ["直接复制载荷",fmt(s.payload)+" B"],["新索引及封装",fmt(s.bytes-s.payload)+" B"]]);
}
function render(){
 if(tab===2&&!d.subset.order.includes(frame))frame=3;
 document.querySelectorAll("nav button").forEach((b,i)=>b.setAttribute("aria-pressed",String(i===tab)));
 set("title",title[tab]);set("lead",lead[tab]);
 ["range","temporal","subset"].forEach((id,i)=>$(id).hidden=tab!==i);
 $("frames").querySelectorAll("button").forEach(b=>b.remove());
 for(const f of tab===2?d.subset.order:[0,1,2,3])button($("frames"),String(f),()=>{frame=f;render()},frame===f);
 set("legend",["金框为查询窗口，亮区为命中瓦片","白圈为所选像素","金框为直拷范围"][tab]);
 set("caption",["切换源帧检查窗口位置，或点击图中任意位置查看时序。","点击热图或按方向键移动，数值从左上角 (0, 0) 开始。","原点 (16, 16)，尺寸 64 × 32。每帧复制 4 列 × 2 行瓦片。"][tab]);
 draw();[ranges,temporal,subset][tab]();
}
document.querySelectorAll("nav button").forEach((b,i)=>b.onclick=()=>{tab=i;render()});
$("image").onclick=e=>{
 const r=e.currentTarget.getBoundingClientRect();x=Math.max(0,Math.min(95,Math.floor((e.clientX-r.left)*96/r.width)));
 y=Math.max(0,Math.min(63,Math.floor((e.clientY-r.top)*64/r.height)));tab=1;render();
};
$("image").onkeydown=e=>{
 const dir={ArrowUp:[0,-1],ArrowDown:[0,1],ArrowLeft:[-1,0],ArrowRight:[1,0]}[e.key];
 if(!dir)return;e.preventDefault();x=Math.max(0,Math.min(95,x+dir[0]));y=Math.max(0,Math.min(63,y+dir[1]));tab=1;render();
};
function proof(name,text){
 const box=document.createElement("div"),h=document.createElement("b"),p=document.createElement("p");
 h.textContent=name;p.textContent=text;box.append(h,p);$("proof").append(box);
}
const pub=d.evidence.public,http=d.evidence.http;
if(pub){
 proof("独立实测 · NASA/SDO 公开浏览图",pub.queries+" 个窗口的读取从 "+pub.before+" 次降至 "+pub.after+" 次，含一次打开。另核对 "+fmt(pub.checks)+" 个通道差值区间及 "+pub.copies+" 块复制载荷。缺失掩码由程序模拟。");
 set("credit",pub.credit);
}
if(http)proof("独立实测 · 本机 HTTP Range",http.queries+" 个窗口共 "+http.http_gets+" 次 GET，打开归档 "+http.open_gets+" 次，读取载荷 "+http.payload_gets+" 次。传输 "+fmt(http.http_bytes)+" B，归档大小 "+fmt(http.archive_bytes)+" B。");
$("proof").hidden=!pub&&!http;
set("codec",d.codec);render();
</script></body></html>"""


if __name__ == "__main__":
    main()
