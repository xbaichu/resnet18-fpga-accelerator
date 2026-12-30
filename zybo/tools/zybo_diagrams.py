"""Validate each visible edge before emitting the TikZ source."""
import csv
from collections import defaultdict
import json
import sys
from pathlib import Path

base, out = map(Path,sys.argv[1:])
bd = json.loads((base/'system.bd').read_text())['design']
interfaces = [v['interface_ports'] for v in bd['interface_nets'].values()]
ports = [v['ports'] for v in bd['nets'].values()]
drawing = []
def start():
    drawing.clear()
    drawing.append(r"""\begin{tikzpicture}[x=1mm,y=1mm,
    k/.style={minimum width=34mm,minimum height=14mm,font=\chunho},
    tag/.style={font=\chunho,fill=white,inner sep=.6mm},
    jump/.style={preaction={draw=white,line width=3pt,-,solid}}]""")

def finish(name):
    (out/(name+'.tex')).write_text('\n'.join(drawing+['\\end{tikzpicture}'])+'\n')

def box(name,typ,style,x,y,label,h=14):
    if name in bd['components']:
        actual = bd['components'][name]['vlnv'].split(':')[2]
    else:
        actual = refs[name]
    if actual != typ:
        raise ValueError((name,actual,typ))
    drawing.append(fr'\node[{style},k,minimum height={h}mm] ({name}) at ({x},{y}) {{{label}}};')

def edge(a,b,path,style='flw'):
    if a.split('/')[0] in bd['components']:
        ok = any(a in net and b in net for net in interfaces+ports)
    else:
        ok = pins[a,'OUT'] & pins[b,'IN']
    if not ok:
        raise ValueError((a,b))
    print(a,b, 'OK')
    drawing.append(fr'\draw[{style},jump] {path};')

start()
box('ps','processing_system7','ctl',18,40,r'PS7\\ps',76)
box('gp','axi_protocol_converter','mem',76,70,r'Đổi giao thức\\gp')
box('cnn','zybo_board_core','cal',134,47,r'Lõi ZYBO\\cnn',62)
box('reset','proc_sys_reset','ctl',76,9,r'Đồng bộ reset\\reset')
edge('ps/M_AXI_GP0','gp/S_AXI','(35,70)--node[tag]{GP0}(gp.west)')
edge('gp/M_AXI','cnn/S_AXI','(gp.east)--node[tag]{AXI Lite}(117,70)')
edge('cnn/M_AXI','ps/S_AXI_HP0' ,r'(117,55)--node[tag]{HP0 · đọc và ghi}(35,55)','flm')
edge('cnn/H_AXI','ps/S_AXI_HP1' ,r'(117,46)--node[tag]{HP1 · chỉ đọc}(35,46)','flm')
edge('ps/FCLK_RESET0_N','reset/ext_reset_in','(35,9)--node[tag]{Reset 0N}(reset.west)','flc')
edge('reset/peripheral_aresetn','gp/aresetn','(60,16)--(60,63) node[pos=.20,tag,rotate=90]{aresetn}','flc')
edge('reset/peripheral_reset','cnn/rst','(reset.east)-|(135,16) node[pos=.35,tag]{rst}','flc')
edge('ps/FCLK_CLK0','cnn/clk','(35,36)--node[tag,pos=.14]{FCLK0}(117,36)','flh')
edge('ps/FCLK_CLK0','gp/aclk','(92,36)--(92,63) node[pos=.52,tag,right]{aclk}','flh')
edge('ps/FCLK_CLK0','reset/slowest_sync_clk','(92,36)--(92,16)','flh')
drawing.append(r'\fill[hs] (92,36) circle (.8);')
finish('bd')

def load(top):
    refs = {}
    pins = defaultdict(set)
    with (base/(top+'.csv')).open() as f:
        for row in csv.DictReader(f):
            if not row['net']:
                continue
            name = row['cell'].split('[')[0]
            refs[name] = row['ref']
            port = row['pin'].split('[')[0]
            pins[name+'/'+port,row['dir']].add(row['net'])
    if refs['TOP'] != top:
        raise ValueError(top)
    return refs,pins

refs,pins = load('zybo_core')
start()
box('regs','zybo_regs','ctl',18,78,r'regs\\Thanh ghi')
box('control','zybo_control','ctl',76,78,r'control\\Điều phối')
box('high','zybo_dma','mem',134,78,r'high · HP1\\Đọc trọng số')
box('dma','zybo_dma','mem',18,43,r'dma · HP0\\Đọc và ghi')
box('compute','zybo_compute','cal',76,43,r'compute\\Tính cặp điểm')
box('stream','zybo_stream','cal',76,10,r'stream\\Hậu xử lý')
edge('regs/start','control/start',r'(regs)--node[tag]{start}(control)','flh')
edge('control/hp_go','high/rd_go',r'(control)--node[tag]{hp\_go}(high)','flh')
edge('control/rd_go','dma/rd_go',r'(66,71)--(66,61)--(18,61)--(dma) node[pos=.5,tag]{rd\_go}','flh')
edge('control/start_row','compute/start_row',r'(control)--node[tag]{start\_row}(compute)','flh')
edge('compute/sum_x','stream/sum_x',r'(compute)--node[tag]{sum\_x}(stream)','flp')
edge('stream/wr_data','dma/wr_data',r'(stream.west)-|(dma.south) node[pos=.26,tag]{wr\_data}')
for name in ['rd_data_reg','high_data_reg']:
    if not refs[name].startswith('RTL_REG'):
        raise ValueError(name)
drawing.append(r'\node[act,minimum width=15mm] (lowreg) at (47,43) {64 bit};')
drawing.append(r'\node[act,minimum width=22mm] (hireg) at (134,43) {64 bit};')
edge('dma/rd_data','rd_data_reg/D','(dma)--(lowreg)')
edge('rd_data_reg/Q','compute/data','(lowreg)--(compute)')
edge('high/rd_data','high_data_reg/D','(high)--(hireg)')
edge('high_data_reg/Q','compute/high_data',r'(hireg)--node[tag]{high\_data}(compute)')
finish('core')

refs,pins = load('zybo_product')
start()
for name,label,x,y in [
        ('pair_xy_reg','Ghép X, Y · 25 bit',21,52),
        ('w1_reg','Trọng số · 8 bit',21,14),
        ('mul0_i','Nhân có dấu',21,33),
        ('mul_reg','mul · 33 bit',76,33),
        ('product_reg','product · 33 bit',76,8),
        ('ax_reg','ax · 16 bit',132,8),
        ('ay0_i','Cộng bit bù',132,33),
        ('ay_reg','ay · 16 bit',132,58)]:
    typ = {'mul0_i':'RTL_MULT0','ay0_i':'RTL_ADD'}.get(name,'RTL_REG__BREG_1')
    box(name,typ,'cal' if typ in ('RTL_MULT0','RTL_ADD') else 'act',x,y,label)
def bus(a,b,n,path):
    if len(pins[a,'OUT'] & pins[b,'IN'])!=n:
        raise ValueError((a,b,len(pins[a,'OUT'] & pins[b,'IN'])))
    edge(a,b,path,'flp')
bus('pair_xy_reg/Q','mul0_i/I0',25,'(pair_xy_reg)--(mul0_i)')
bus('w1_reg/Q','mul0_i/I1',8,'(w1_reg)--(mul0_i)')
bus('mul0_i/O','mul_reg/D',33,'(mul0_i)--(mul_reg)')
bus('mul_reg/Q','product_reg/D',33,'(mul_reg)--(product_reg)')
bus('product_reg/Q','ax_reg/D',16,'(product_reg)--node[tag]{[15:0]}(ax_reg)')
bus('product_reg/Q','ay0_i/I0',16,'(87,15)--(87,22)--(96,22)|-(ay0_i.west) node[pos=.76,tag]{[32:17]}')
bus('product_reg/Q','ay0_i/I1',1,'(90,15)--(90,18)-|(132,26) node[pos=.35,tag]{[16]}')
bus('ay0_i/O','ay_reg/D',16,'(ay0_i)--(ay_reg)')
finish('product')
