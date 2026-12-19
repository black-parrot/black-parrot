
#include "svdpi.h"

#include <riscv/cfg.h>
#include <riscv/csrs.h>
#include <riscv/debug_module.h>
#include <riscv/devices.h>
#include <riscv/encoding.h>
#include <riscv/log_file.h>
#include <riscv/processor.h>
#include <riscv/simif.h>

#include <fesvr/memif.h>
#include <fesvr/elfloader.h>
#include <riscv/sim.h>
#include <fesvr/htif.h>
#include <vector>
#include <map>
#include <string>
#include <memory>
#include <sys/mman.h>
#include <sys/types.h>

#include <mutex>

static cfg_t cfg;
static std::vector<std::pair<reg_t, abstract_mem_t*>> mems;
static std::vector<device_factory_sargs_t> plugin_device_factories;
static std::vector<std::string> args;
static debug_module_config_t dm_config;

static sim_t* handle = nullptr;
static std::once_flag handle_init_once, handle_fini_once;

// https://github.com/ucb-bar/testchipip/blob/edacb214f081e5034f131af74efa0ac5f4452ee6/src/main/resources/testchipip/csrc/cospike_impl.cc#L29
class loadmem_memif_t : public memif_t {
    public:
        loadmem_memif_t(uint8_t* _data, size_t _start) : memif_t(nullptr), data(_data), start(_start) {}
        void write(addr_t taddr, size_t len, const void* src) override
        {
            addr_t addr = taddr - start;
            memcpy(data + addr, src, len);
        }
        void read(addr_t taddr, size_t len, void* bytes) override {
            assert(false);
        }
        endianness_t get_target_endianness() const override {
            return endianness_little;
        }
    private:
        uint8_t* data;
        size_t start;
};

// BlackParrot's mtvec and stvec only have direct mode: MODE always reads 0
class direct_tvec_csr_t : public tvec_csr_t {
    public:
        using tvec_csr_t::tvec_csr_t;
    protected:
        bool unlogged_write(const reg_t val) noexcept override {
            return tvec_csr_t::unlogged_write(val & ~(reg_t)3);
        }
};

// BlackParrot's xepc, xtval and dpc keep bits W:0 of an address, sign-extended,
// where W is max(vaddr_width, paddr_width), 40 by default: every valid Sv39 and
// physical address fits. A value that doesn't fit is stored as an invalid
// address instead: bits 63:39 set, bit 38 clear, bits 37:0 kept.
static const int bp_addr_bits = 41;
// Its PCs are 39 bits: see cosim_trap
static const int bp_pc_bits = 39;

static reg_t bp_invalid_addr(reg_t v) {
    return 0xffffff8000000000ULL | (v & 0x3fffffffffULL);
}
// v if it is a sign extension of bit (bits - 1), else bp_invalid_addr(v)
static reg_t bp_fit_addr(reg_t v, int bits) {
    int64_t hi = (int64_t)v >> (bits - 1);
    return (hi == 0 || hi == -1) ? v : bp_invalid_addr(v);
}

template <class csr_base_t>
class bp_addr_csr_t : public csr_base_t {
    public:
        using csr_base_t::csr_base_t;
    protected:
        bool unlogged_write(const reg_t val) noexcept override {
            return csr_base_t::unlogged_write(bp_fit_addr(val, bp_addr_bits));
        }
};

// Sets Spike up as BlackParrot's default configuration: Sv39, its PMP
// entries, a read-only misa, direct-mode trap vectors and the addresses xepc,
// xtval and dpc keep. Without a device tree (sim_t's dtb_enabled), Spike
// configures none of the MMU or PMP itself.
static void match_blackparrot(processor_t *p, int pmps) {
    p->set_pmp_num(pmps);
    p->set_max_vaddr_bits(39);
    p->reset();

    state_t *s = p->get_state();
    // misa also reports non-standard extensions (X)
    reg_t misa = s->misa->read() | (1ULL << ('X' - 'A'));
    s->csrmap[CSR_MISA] = std::make_shared<const_csr_t>(p, CSR_MISA, misa);

    s->mtvec = std::make_shared<direct_tvec_csr_t>(p, CSR_MTVEC);
    s->csrmap[CSR_MTVEC] = s->mtvec;
    s->nonvirtual_stvec = std::make_shared<direct_tvec_csr_t>(p, CSR_STVEC);
    s->stvec = std::make_shared<virtualized_csr_t>(p, s->nonvirtual_stvec, s->vstvec);
    s->csrmap[CSR_STVEC] = s->stvec;

    s->mepc = std::make_shared<bp_addr_csr_t<epc_csr_t>>(p, CSR_MEPC);
    s->csrmap[CSR_MEPC] = s->mepc;
    s->mtval = std::make_shared<bp_addr_csr_t<basic_csr_t>>(p, CSR_MTVAL, 0);
    s->csrmap[CSR_MTVAL] = s->mtval;
    s->nonvirtual_sepc = std::make_shared<bp_addr_csr_t<epc_csr_t>>(p, CSR_SEPC);
    s->sepc = std::make_shared<virtualized_csr_t>(p, s->nonvirtual_sepc, s->vsepc);
    s->csrmap[CSR_SEPC] = s->sepc;
    s->nonvirtual_stval = std::make_shared<bp_addr_csr_t<basic_csr_t>>(p, CSR_STVAL, 0);
    s->stval = std::make_shared<virtualized_csr_t>(p, s->nonvirtual_stval, s->vstval);
    s->csrmap[CSR_STVAL] = s->stval;
    s->dpc = std::make_shared<bp_addr_csr_t<dpc_csr_t>>(p, CSR_DPC);
    s->csrmap[CSR_DPC] = s->dpc;

    // No Sdtrig: the trigger CSRs don't exist (Spike keeps tselect even with
    // no triggers)
    for (int csr : {CSR_TSELECT, CSR_TDATA1, CSR_TDATA2, CSR_TDATA3, CSR_TINFO, CSR_TCONTROL, CSR_SCONTEXT})
        s->csrmap.erase(csr);
}

extern "C" void* cosim_init(int ncpus, int memsize, int pmps, const char* prog_name) {
    size_t memory_size = memsize;
    size_t base = 0x80000000;
    size_t size = memory_size*1024*1024;

    std::call_once(handle_init_once, [&] {
        uint8_t *data = (uint8_t*) mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
        mems.push_back(std::make_pair(base, new mem_t(size)));
        cfg.bootargs = nullptr;
        // The extensions of BlackParrot's default configuration
        cfg.isa = "rv64imafdc_zicsr_zifencei_zicntr_zihpm_zba_zbb_zbs_zicbom_zicboz";
        cfg.priv = "msu";
        cfg.start_pc = base;
        cfg.pmpregions = pmps;
        // No debug triggers: tselect and tdata* are illegal
        cfg.trigger_count = 0;

        args.push_back(prog_name);

        handle = new sim_t(&cfg, false,
                mems,
                plugin_device_factories,
                args,
                dm_config, nullptr,
                false, nullptr,
                false,
                nullptr,
                0
                );

        reg_t entry;
        loadmem_memif_t loadmem_memif(data, base);
        load_elf(prog_name, &loadmem_memif, &entry, 0);

        bus_t temp_mem_bus;
        for (auto& pair : mems) temp_mem_bus.add_device(pair.first, pair.second);

        printf("Matching spike memory initial state for region %lx-%lx\n", base, base + size);
        if (!temp_mem_bus.store(base, size, data)) {
            printf("Error, unable to match memory at address %lx\n", base);
            abort();
        }

        std::shared_ptr<mem_t> host = std::make_shared<mem_t>(1 << 20);
        handle->add_device(0x100000, host);

        match_blackparrot(handle->get_core(0), pmps);

        // Commit logging records each instruction's register writes
        handle->configure_log(false, true);
        handle->get_core(0)->get_state()->pc = base;
        handle->set_debug(0);
    });

    return handle;
}

// CSRs whose values Spike can't predict (counters, pending interrupts) or that
// identify the implementation: a read of one takes BlackParrot's value
static bool csr_is_nondeterministic(int csr) {
    return (csr >= CSR_CYCLE && csr <= CSR_HPMCOUNTER31)
        || (csr >= CSR_MCYCLE && csr <= CSR_MHPMCOUNTER31)
        || csr == CSR_MIP || csr == CSR_SIP
        || csr == CSR_MVENDORID || csr == CSR_MARCHID || csr == CSR_MIMPID;
}

extern "C" int cosim_step(sim_t *sim_pointer,
        int hartid,
        uint64_t pc,
        uint32_t insn,
        uint64_t wdata,
        uint64_t status) {

    processor_t *p = sim_pointer->get_core(0);
    state_t *s = p->get_state();
    uint64_t emu_pc = s->pc;

    if (pc != s->pc) {
        printf("[error] EMU PC %016" PRIx64 ", DUT PC %016" PRIx64 "\n", emu_pc, pc);
        return 5;
    }

    p->step(1);

    // csrrw, csrrs, csrrc and their immediate forms
    int rd = (insn >> 7) & 0x1f;
    bool csr_read = ((insn & 0x7f) == 0x73) && (((insn >> 12) & 0x3) != 0) && (rd != 0);
    if (csr_read && csr_is_nondeterministic(insn >> 20)) {
        s->XPR.write(rd, wdata);
        return 0;
    }

    for (auto &regwrite : s->log_reg_write) {
        int emu_rd = regwrite.first >> 4;
        int emu_type = regwrite.first & 0xf;
        uint64_t emu_wdata = regwrite.second.v[0];

        // 0: an integer register (x0 never changes), 1: a floating-point register
        if ((emu_type == 0 && emu_rd != 0) || emu_type == 1) {
            if (wdata != emu_wdata) {
                printf("[error] EMU PC %016" PRIx64 ", DUT PC %016" PRIx64 "\n", emu_pc, pc);
                printf("[error] EMU INSN %08x, %s%d\n", insn, emu_type ? "f" : "x", emu_rd);
                printf("[error] EMU WDATA %016" PRIx64 ", DUT WDATA %016" PRIx64 "\n", emu_wdata, wdata);
                return 3;
            }
        }
    }

    return 0;
}

extern "C" int cosim_trap(sim_t *sim_pointer,
         int hartid,
         uint64_t cause) {
    processor_t *p = sim_pointer->get_core(0);
    state_t *s = p->get_state();
    reg_t pc = s->pc;
    p->step(1);

    // BlackParrot's PCs are 39 bits, so a trap at a PC that isn't a sign
    // extension of bit 38 (after a jump or return to an address that doesn't
    // fit) reports that PC, and a fetch fault's address, as an invalid address
    bool m = s->prv == PRV_M;
    csr_t_p epc = m ? s->mepc : s->nonvirtual_sepc;
    csr_t_p tval = m ? s->mtval : s->nonvirtual_stval;
    reg_t trap_cause = (m ? s->mcause : s->nonvirtual_scause)->read();
    if (bp_fit_addr(pc, bp_pc_bits) != pc)
        epc->write(bp_invalid_addr(pc));
    if (trap_cause == CAUSE_MISALIGNED_FETCH || trap_cause == CAUSE_FETCH_ACCESS || trap_cause == CAUSE_FETCH_PAGE_FAULT)
        tval->write(bp_fit_addr(tval->read(), bp_pc_bits));
    return 0;
}

extern "C" void* cosim_finish(sim_t *sim_pointer) {
    std::call_once(handle_fini_once, [&] {
        std::cout << "Terminating Spike cosimulation" << std::endl;
        delete sim_pointer;
    });
    return NULL;
}
