"""Read the pre-edge dump from trace.sh, check against the two integer tensors."""
import gzip
import struct
import sys
from pathlib import Path

base, out = map(Path, sys.argv[1:])
fields = set("""
m_arvalid m_arready m_araddr m_arlen m_rvalid m_rready m_rlast rout
push_high push low_valid high_valid low_row high_row pending commit commit_row
prefetch sum_enable active turn take put_line fill_pos issued first last ready_pair
sim_acc sim_acc_valid sim_pre_valid sim_pre sum_x sum_y
""".split())
codes, samples, state = {}, {}, {}
with gzip.open(base/'short.vcd.gz','rt') as f:
    scope = []
    for line in f:
        z = line.split()
        if not z:
            continue
        if z[0] == '$scope':
            scope.append(z[2])
        elif z[0] == '$upscope':
            scope.pop()
        elif z[0] == '$var' and z[4] in fields:
            if z[4] in ('commit', 'commit_row', 'push') and scope[-1] != 'weights':
                continue
            codes.setdefault(z[4], z[3])
        elif z[0] == '$enddefinitions':
            break
    assert codes.keys() == fields, fields-codes.keys()
    ids = set(codes.values())
    for line in f:
        if line.startswith('#'):
            t = int(line[1:])
            assert t % 8000 == 0
            state = state.copy()
            samples[t//8000] = state
        elif line.startswith('b'):
            v, k = line.split()
            if k in ids:
                state[k] = int(v[1:], 2)
        elif line[0] in '01' and line[1:].strip() in ids:
            state[line[1:].strip()] = int(line[0])

for i in range(min(samples)+1,max(samples)+1):
    samples.setdefault(i, samples[i-1])
samples = dict(sorted(samples.items()))

def val(i, name):
    return samples[i][codes[name]]

def signed(n, bits):
    return (n + (1 << (bits-1))) % (1 << bits) - (1 << (bits-1))

def check(name, bits, fmt):
    ticks = [i for i in samples if val(i, 'sim_'+name+'_valid')]
    gold = (base/(name+'.bin')).read_bytes()
    for j, i in enumerate(ticks):
        expected = struct.unpack_from(fmt, gold, j*struct.calcsize(fmt))[0]
        got = signed(val(i, 'sim_'+name), bits)
        if got != expected:
            raise ValueError((name, i, j, expected, got))
    print(name, len(ticks), ticks[:2], ticks[32], 'OK')
    return ticks

acc = check('acc',24,'<i')
pre = check('pre',8,'b')
def wave(name, ticks, rows, highlights):
    print(name, ticks[0], ticks[-1], len(ticks), highlights)
    assert 30 <= len(ticks) <= 80 and len(rows) <= 9
    dx = 130 / len(ticks)
    tex = [r'\begin{tikzpicture}[x=1mm,y=1mm,font=\fontsize{9}{10}\selectfont,inner sep=0pt]',
           r'\node[anchor=east] at (-2,0) {Nhịp};']
    # Cycle ruler. Numbers and long ticks mark the start of a cycle, yellow bands have their own number above.
    foot = -7*len(rows)-3
    width = len(ticks)*dx
    marked = sorted(ticks.index(i) for i in highlights)
    while marked:
        j = k = marked.pop(0)
        while marked and marked[0]==k+1:
            k = marked.pop(0)
        x, z = j*dx, (k+1)*dx
        tex.append(fr'\fill[new] ({x},-2) rectangle ({z},{foot});')
        text = str(ticks[j]) if j==k else f'{ticks[j]}–{ticks[k]}'
        tex.append(fr'\node[fill=new,draw=newe,rounded corners=.5mm,inner sep=.5mm,font=\fontsize{{8}}{{8}}\selectfont\bfseries] (h{j}) at ({(x+z)/2},4.6) {{{text}}};')
        tex.append(fr'\draw[newe,line width=.5pt] (h{j}.south)--({(x+z)/2},-2);')
    for j,i in enumerate(ticks):
        x = j*dx
        if i%5==0:
            # Drop numbers too close to a yellow label. Dense figures show only multiples of ten.
            near = any(abs(x-(ticks.index(h)+.5)*dx)<3 for h in highlights)
            if not near and (dx>3 or i%10==0):
                tex.append(fr'\node at ({x},.3) {{{i}}};')
            tex.append(fr'\draw[soft!45,line width=.4pt] ({x},-2)--({x},{foot});')
            tex.append(fr'\draw[soft,line width=.7pt] ({x},-2)--++(0,1);')
        else:
            if dx>3:
                tex.append(fr'\draw[soft!16,line width=.3pt] ({x},-2)--({x},{foot});')
            tex.append(fr'\draw[soft,line width=.4pt] ({x},-2)--++(0,.5);')
    tex.append(fr'\draw[soft,line width=.7pt] (0,-2)--({width},-2);')
    annotations = []
    for r,row in enumerate(rows,1):
        label, signal, *bus = row
        y = -7*r
        tex.append(fr'\node[anchor=east] at (-2,{y}) {{{label}}};')
        if not bus:
            points = []
            for j,i in enumerate(ticks):
                h = y + (1.8 if (val(i,signal) if signal!='read' else val(i,'active') and not val(i,'turn') and not val(i,'take')) else -1.8)
                points.extend([f'({j*dx},{h})',f'({(j+1)*dx},{h})'])
            tex.append(r'\draw[wt,line width=.65pt] '+'--'.join(points)+';')
        else:
            values = [bus[0](i,val(i,signal)) for i in ticks]
            j = 0
            while j<len(values):
                k = j+1
                while k<len(values) and values[k]==values[j]:
                    k += 1
                x,z = j*dx,k*dx
                if values[j] is None:
                    tex.append(fr'\draw[soft!60] ({x},{y})--({z},{y});')
                else:
                    if name=='pair':
                        # A cycle too narrow for a number gets a solid cell, and adjacent labels are merged.
                        tex.append(fr'\fill[mp] ({x},{y-2.4}) rectangle ({z},{y+2.4});')
                        anchor, xpos = ('east',x) if k>len(values)-4 else ('west',z)
                        text = values[j] if values[j]!='' else f'$x$: {pair[0]}, $y$: {pair[1]}'
                        annotations.append(fr'\node[anchor={anchor},fill=softm,draw=mp,line width=.5pt,minimum height=4.8mm,inner xsep=1mm] at ({xpos},{y}) {{{text}}};')
                        j = k
                        continue
                    tex.append(fr'\draw[mp,fill=softm] ({x},{y})--({x+.4},{y+2.4})--({z-.4},{y+2.4})--({z},{y})--({z-.4},{y-2.4})--({x+.4},{y-2.4})--cycle;')
                    tex.append(fr'\node[font=\fontsize{{8.4}}{{9}}\selectfont] at ({(x+z)/2},{y}) {{{values[j]}}};')
                j=k
    tex.extend(annotations)
    for j in range(1,len(ticks)):
        if ticks[j]!=ticks[j-1]+1:
            tex.append(fr'\node[fill=white] at ({j*dx},-2) {{//}};')
            for r in range(1,len(rows)+1):
                tex.append(fr'\node[fill=white] at ({j*dx},{-7*r}) {{//}};')
    if name=='axi':
        for j,i in enumerate(i for i in ticks if val(i,'m_arvalid') and val(i,'m_arready')):
            tex.append(fr'\node at ({15+j*34},-63) {{{j} = 0x{val(i,"m_araddr"):08X}}};')
    (out/(name+'.tex')).write_text('\n'.join(tex+['\\end{tikzpicture}'])+'\n')

def raw(i,v):
    return v

a = next(i for i in samples if val(i,'rout')==4)
end = next(i for i in samples if i>a and val(i,'m_rlast') and val(i,'m_rready') and val(i,'m_rvalid'))
start = next(i for i in samples if val(i,'m_arvalid'))
addr = val(start,'m_araddr')
ticks = range(start-2,end+2)
assert all((val(i,'m_araddr')-addr)%128==0 for i in ticks if val(i,'m_arvalid'))
print('base',hex(addr))
wave('axi',ticks,[
 ('ARVALID','m_arvalid'),('ARREADY','m_arready'),
 ('ARADDR / cụm','m_araddr',lambda i,v:(v-addr)//128 if val(i,'m_arvalid') else None),
 ('ARLEN','m_arlen',raw),('RVALID','m_rvalid'),('RREADY','m_rready'),
 ('RLAST','m_rlast'),('rout','rout',raw)], [a,end])
b = next(i for i in samples if val(i,'pending'))
assert val(b-1,'low_valid') and val(b-1,'high_valid')
for j,n in enumerate(['low_row','high_row']):
    assert val(b+j,'commit') and val(b+j,'commit_row')==val(b-1,n)
    print(n,val(b-1,n))
wave('hp',range(b-15,b+15),[
 ('HP0 nhận','push'),('HP1 nhận','push_high'),('HP0 đủ hàng','low_valid'),
 ('HP1 đủ hàng','high_valid'),('Hàng HP0','low_row',raw),('Hàng HP1','high_row',raw),
 ('pending','pending'),('Ghi kho','commit'),('Hàng ghi','commit_row',lambda i,v:v if val(i,'commit') else None)], [b,b+1])
c = next(i for i in samples if val(i,'active') and val(i,'prefetch') and val(i,'issued')
         and val(i,'sum_enable') and not val(i,'turn') and not val(i,'take')
         and val(i+1,'take') and val(i+1,'turn'))
origin = next(val(i,'fill_pos') for i in range(c-5,c+25) if val(i,'take'))
print('origin', origin)
wave('ring',range(c-5,c+25),[
 ('Nạp trước','prefetch'),('Cộng dồn','sum_enable'),('Nhận từ DMA','put_line'),
 ('Lượt','turn',raw),('Đọc vòng','read'),('Ghi vào vòng','take'),
 ('Ô ghi trừ gốc','fill_pos',lambda i,v:v-origin if val(i,'take') else None)], [c,c+1])
s = next(i for i in samples if val(i,'first') and val(i,'issued'))
e = next(i for i in samples if val(i,'ready_pair'))
pair = [signed(val(e,n),24) for n in ['sum_x','sum_y']]
assert pair == [signed(val(acc[j],'sim_acc'),24) for j in (0,32)]
print('pair',s,e,pair,[val(pre[j],'sim_pre') for j in (0,32)])
# Only the two labelled samples of filter zero are singled out by the strobes.
ticks = list(range(s-4,s+26))+list(range(e-10,pre[32]+2))
wave('pair',ticks,[('valid','issued'),('Đầu cặp','first'),
 ('Cuối cặp','last'),('Cặp sẵn sàng','ready_pair'),
 ('Tổng 24 bit','ready_pair',lambda i,v:'' if v else None),
 ('Tổng hợp lệ','sim_acc_valid'),('INT8 hợp lệ','sim_pre_valid'),
 ('INT8 lọc 0','sim_pre',lambda i,v:signed(v,8) if i in (pre[0],pre[32]) else None)],
 [e,pre[0],pre[32]])
