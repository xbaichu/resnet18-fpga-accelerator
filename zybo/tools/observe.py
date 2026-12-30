"""Create a testbench copy that counts exclusive cycles and samples SAIF."""
from pathlib import Path
src = Path("zybo/sim/core.cpp").read_text()
src = src.replace('#include "axi.hpp"', '''#include "axi.hpp"
#if VM_TRACE
#include "verilated_saif_c.h"
#endif''')
src = src.replace('    Stats st;', '''    Stats st;
    std::array<U64,5> cost{};
    U64 dual=0;
#if VM_TRACE
    VerilatedSaifC saif;
    U64 half=0;
#endif''')
src = src.replace('                st.cycles++;', '''                st.cycles++;
                int bucket = d.sim_mac ? 0 :
                             d.sim_weight || d.sim_high ? 1 :
                             d.sim_line || d.sim_skip ? 2 :
                             !d.sim_coeff && (d.sim_wait_read || d.sim_wait_write) ? 3 : 4;
                cost[bucket]++;
                dual+=d.sim_weight && d.sim_high;''')
src = src.replace('                st=Stats{};', '                st=Stats{}; cost={}; dual=0;')
src = src.replace('                st.print(o.name);', '''                st.print(o.name);
                std::cout<<"COST "<<o.name;
                for (auto v:cost) std::cout<<" "<<v;
                std::cout<<" "<<dual<<std::endl;''')
src = src.replace('        d.rst=1;', '''#if VM_TRACE
        Verilated::traceEverOn(true);
        d.trace(&saif,99);
        saif.set_time_resolution("1ns");
        saif.open(std::getenv("SAIF"));
#endif
        d.rst=1;''')
src = src.replace('        d.clk=1; d.eval();', '''#if VM_TRACE
        bool take=inspect && d.sim_busy && (st.cycles-1)%4093<128;
        if (take) saif.dump(uint64_t(4*half++));
#endif
        d.clk=1; d.eval();
#if VM_TRACE
        if (take) saif.dump(uint64_t(4*half++));
#endif''')
src = src.replace('    ~Bench(){d.final();}', '''    ~Bench(){
#if VM_TRACE
        saif.close();
        std::cout<<"SAMPLES "<<half/2<<std::endl;
#endif
        d.final();
    }''')
Path("build/observed.cpp").write_text(src)
