"""Render Vivado physical CSV exports with Pycairo. Coordinates are in points."""
import cairo
import csv
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

base, out = map(Path,sys.argv[1:])
def rows(name):
    with (base/(name+'.csv')).open() as f:
        return list(csv.DictReader(f))

def begin(name,w,h):
    global pdf, ctx
    pdf = cairo.PDFSurface(str(out/(name+'.pdf')),w,h)
    ctx = cairo.Context(pdf)
    ctx.set_source_rgb(1,1,1)
    ctx.paint()
    ctx.select_font_face('Times New Roman')

def color(c):
    ctx.set_source_rgb(*[int(c[k:k+2],16)/255 for k in (0,2,4)])

def rect(x,y,w,h,c):
    color(c)
    ctx.rectangle(x,y,w,h)
    ctx.fill()

def text(x,y,s,size=10,c='243447',align=0):
    ctx.set_font_size(size)
    color(c)
    ctx.move_to(x-align*ctx.text_extents(s).x_advance,y)
    ctx.show_text(s)

def line(a,b,c,w):
    color(c)
    ctx.set_line_width(w)
    ctx.move_to(*a)
    ctx.line_to(*b)
    ctx.stroke()

tiles = {r['tile']:(int(r['x']),int(r['y'])) for r in rows('tiles')}
sites = {r['site']:r for r in rows('sites')}
cells = {r['name']:r for r in rows('cells')}
groups = [
 ('/weights/', 'Kho trọng số', '1369ae'),
 ('/tile/|/filter', 'Dàn nhân', '8749b4'),
 ('/compute/', 'Vòng hàng và địa chỉ','079578'),
 ('/control/|/regs/', 'Điều khiển, thanh ghi','db771c'),
 ('/dma/|/high/', 'DMA', 'cc3150'),
 ('/stream/|/maxpool/', 'Hậu xử lý','408126'),
 ('/gp/', 'Đổi AXI','078ba9'),
 ('/reset/', 'Reset','a15128'),
 ('', 'Phần còn lại','576372')]
counts = Counter()
with (base/'placed.csv').open('w') as f:
    w = csv.writer(f)
    w.writerow('name ref loc bel tile grid_x grid_y rpm_x rpm_y group'.split())
    for n,r in cells.items():
        s = sites[r['loc']]
        g = next(i for i,(pat,_,_) in enumerate(groups) if re.search(pat,n))
        r['group'] = g
        counts[g] += 1
        w.writerow([n,r['ref'],r['loc'],r['bel'],s['tile'],*tiles[s['tile']],s['rpm_x'],s['rpm_y'],groups[g][1]])
util = (base/'route.util.rpt').read_text()
for key,refs in [('LUT as Logic',('LUT',)),('Slice LUTs',('LUT','RAMD','RAMS','SRL')),
                 ('Slice Registers',('FD',)),('DSPs',('DSP48',)),('Block RAM Tile',('RAMB36',))]:
    selected = [r for r in cells.values() if r['ref'].startswith(refs)]
    used = len({(r['loc'],r['bel'].split('.')[-1][0]) for r in selected}) if 'LUT' in key else len(selected)
    target = int(re.search(r'\|\s*'+key+r'\s*\|\s*(\d+)',util)[1])
    print(key,'logical',len(selected),'physical',used,'report',target)
    if used!=target:
        raise ValueError(key)

def rpm(s):
    return 6+1.82*int(s['rpm_x']), 306-1.5*int(s['rpm_y'])

begin('placed',450,315)
for s in sites.values():
    x,y = rpm(s)
    rect(x-1.2,y-1.2,2.4,2.4,'e6ebef')
for r in sorted(cells.values(),key=lambda r:r['ref'].startswith(('RAMB','DSP'))):
    x,y = rpm(sites[r['loc']])
    size = 4.8 if r['ref'].startswith('RAMB') else 3.6 if r['ref'].startswith('DSP') else .86
    if r['loc'].startswith('SLICE'):
        # Display the four BEL rows and LUT/FF columns within a site.
        bel = r['bel'].split('.')[-1]
        if bel[0] in 'ABCD':
            y += (1.5-'ABCD'.index(bel[0]))*.69
            x += .72 if 'FF' in bel else -.72 if 'LUT' in bel else 0
    rect(x-size/2,y-size/2,size,size,groups[r['group']][2])
for i,(_,label,c) in enumerate(groups):
    y = 33+i*21
    rect(300,y-7,7,7,c)
    text(312,y,label)
    text(447,y,str(counts[i]),align=1)
print('blocks',counts)
for i,(size,label) in enumerate([(4.8,'BRAM36'),(3.6,'DSP48'),(.86,'Ô khác'),(2.4,'Nền vị trí')]):
    y = 239+i*17
    rect(303-size/2,y-3-size/2,size,size,'576372' if i!=3 else 'e6ebef')
    text(312,y,label)
pdf.finish()

physical = rows('physical')
status = (base/'route.status.rpt').read_text()
assert len({r['node'] for r in physical}) == len(physical) == int(re.search(r'fully routed nets\.+\s*:\s*(\d+)',status)[1])
density = Counter(t for r in physical for t in set(r['tiles'].split()))
print('nets',len(physical), 'tiles',len(density), density.most_common(3))
begin('routes',450,274)
levels = [0,1,5,15,30,60,100,200]
colors = ['f0f3f6','d2e5f6','99cfec','5cb8cf','258baa','285195','673885','c23247']
for t,(x,y) in tiles.items():
    if not t.startswith('NULL'):
        k = max(j for j,v in enumerate(levels) if density[t]>=v)
        rect(4+x*2.55,4+y*2.5,2.55,2.5,colors[k])
text(349,32,'Số dây qua tile',11)
for i,k in enumerate(levels):
    y = 56+i*20
    rect(350,y-8,12,9,colors[i])
    hi = levels[i+1]-1 if i+1<len(levels) else max(density.values())
    text(369,y,str(k) if hi==k else f'{k} – {hi}')
text(349,235,f'{len(physical):,} dây'.replace(',','.'))
text(349,251,f'{len(density):,} tile có dây'.replace(',','.'))
pdf.finish()

path = rows('path')
timing = (base/'route.time.rpt').read_text().split('Slack (MET)')[1]
assert path[0]['cell']+'/C' in timing and path[-1]['pin'] in timing
assert all(r['slack']=='0.115' for r in path)
assert len(path)%2==0
seq = list(dict.fromkeys(r['cell'] for r in path))
def tile(n):
    return sites[cells[n]['loc']]['tile']

wires = rows('wires')
tracks = []
for src,dst in zip(path[::2],path[1::2]):
    assert src['net']==dst['net']
    a,b = tile(src['cell']),tile(dst['cell'])
    pips = [p for p in wires if p['net']==src['net']]
    pred = {p['dst']:p for p in pips}
    # Keep only chains reaching the next timing cell, excluding remote fan-out.
    ends = [p for p in pips if p['tile']==b]
    if not ends and a!=b:
        assert dst['pin'].endswith('/CI') and len(pips)==1
    if not ends:
        tracks.append([a,b])
    for last in ends:
        track = [b]
        while last:
            track.append(last['tile'])
            last = pred.get(last['src'])
        tracks.append([a]+track[::-1])
    print(src['cell'],src['net'],dst['cell'],a,b)
coords = [tiles[t] for track in tracks for t in track]
x0,y0 = map(min,zip(*coords))
x1,y1 = map(max,zip(*coords))
def xy(t):
    x,y = tiles[t]
    return 24+(x-x0)*398/(x1-x0),20+(y-y0)*129/(y1-y0)
begin('wns',450,231)
for t,(x,y) in tiles.items():
    if x0<=x<=x1 and y0<=y<=y1:
        u,v = xy(t)
        rect(u-1,v-1,2,2,'d4dee8')
for track in tracks:
    ink = 'a03b79' if track[-1]==tile(seq[-1]) else '176799'
    for u,v in zip(track,track[1:]):
        line(xy(u),xy(v),ink,1.45)
        for t in (u,v):
            x,y = xy(t)
            rect(x-1.7,y-1.7,3.4,3.4,ink)
groups = defaultdict(list)
for j,n in enumerate(seq,1):
    groups[tile(n)].append(str(j))
    x,y = 8+((j-1)%3)*150,182+((j-1)//3)*19
    text(x,y,f"{j}   {cells[n]['ref']} · {cells[n]['loc']}",9.5)
for t,ids in groups.items():
    x,y=xy(t)
    w = 20 if len(ids)>1 else 13
    rect(x-w/2,y-6.5,w,13,'8a3d0d')
    text(x,y+3,','.join(ids),9,'ffffff',.5)
pdf.finish()
