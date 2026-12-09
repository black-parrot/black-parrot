![BlackParrot Logo](docs/bp_logo.png)
# BlackParrot: A Linux-Capable Accelerator Host RISC-V Multicore [![License](https://img.shields.io/badge/License-BSD%203--Clause-blue.svg)](https://opensource.org/licenses/BSD-3-Clause) [![CI](https://github.com/black-parrot/black-parrot/actions/workflows/ci.yml/badge.svg)](https://github.com/black-parrot/black-parrot/actions/workflows/ci.yml) [![Contributors](https://img.shields.io/github/contributors/black-parrot/black-parrot.svg?style=flat)]()

BlackParrot aims to be the default open-source, Linux-capable, cache-coherent, RV64GC+ multicore used by the world.
Although originally developed by the University of Washington and Boston University, BlackParrot strives to be community-driven and infrastructure agnostic, a core which is Pareto optimal in terms of power, performance, area and complexity.
In order to ensure BlackParrot is easy to use, integrate, modify and trust, development is guided by three core principles: Be Tiny, Be Modular, and Be Friendly.
Development efforts have prioritized ease of use and silicon validation as first order design metrics, so that users can quickly get started and trust that their results will be representative of state-of-the-art ASIC designs.
BlackParrot is ideal as the basis for a lightweight accelerator host, a standalone Linux core, or as a hardware research platform.

## The BlackParrot manifesto

- Be TINY
    - When deliberating between two options, consider the one with least hardware cost/complexity
- Be Modular
    - Prevent tight coupling between modules by designing latency insensitive interfaces
- Be Friendly
    - Combat NIH, welcome external contributions and strive for infrastructure agnosticism

## Project status

BlackParrot v1.0 was released in March 2020 and has been up and quad core silicon has been running in the lab since April 2020.
BlackParrot v2.0 was released in January 2024 and has been up and running in the lab since then.
BlackParrot v2.1 was released in November 2025

Currently supported:
- RV64IMAFDCSU\_Zfencei\_Zicsr User Mode 20191213 extensions with Privilege Mode 1.11 support
- Baseline user and privileged functionality to run Linux, SPEC and other standard workloads
- Configuration scaling up to a 16-core+ cache coherent multicore with distributed LLC
- Configuration scaling down to an size-optimized single core with < 16 KiB total SRAM
- Experimental micro-coded BP-BedRock cache coherence support (not fully featured)
- Debug mode is NOT SUPPORTED

Development of BlackParrot continues, and we are very excited about what we are releasing next!

## News

We presented BlackParrot at the December 2020 RISC-V Summit! [slides](https://drive.google.com/file/d/1JPIidbk4pTuCgfV8uXorm-SdgOlQ0gTM/view?usp=sharing)

We presented BlackParrot at the ICS 2020 Workshop on RISC-V and OpenPOWER! [slides](https://ics2020.bsc.es/sites/default/files/uploaded/DAN%20PETRISKO%20BlackParrot%20ISC%202020.pdf)

We first announced BlackParrot at FOSDEM 2020! [slides](https://fosdem.org/2020/schedule/event/riscv_blackparrot/attachments/slides/3718/export/events/attachments/riscv_blackparrot/slides/3718/Talk_Slides) [video](https://video.fosdem.org/2020/K.3.401/riscv_blackparrot.mp4) [pdf](https://drive.google.com/file/d/16BXCT1kK3gQ0XKfZPR-K8Zs2E648qFp9/view?usp=sharing)

- A 12nm quad-core BlackParrot multicore chip was taped out in July 2019.
- A 12nm BlackParrot dual-core accelerator host was taped out in July 2020.
- A 28nm heterogeneous dual-core BlackParrot was taped out in August 2022
- A 28nm heterogeneous dual-core BlackParrot was taped out in January 2025.

## Environments

This RTL repo is intended to be used with a specific [SDK](https://github.com/black-parrot-sdk/) and [HDK](https://github.com/black-parrot-hdk/) depending on the simulation / FPGA / ASIC environment desired.
For first-time users of BlackParrot, we recommend starting from the [BlackParrot Simulation Environment](https://github.com/black-parrot/black-parrot-sim), which packages the BlackParrot RTL and SDK in a compatible manner.
We intend to release several examples of BlackParrot environments which package the RTL, SDK and HDK together for evaluation.
Currently, [BlackParrot Simulation](https://github.com/black-parrot/black-parrot-sim) and [ZynqParrot](https://github.com/black-parrot-hdk/zynq-parrot) are supported.
Users can of course set up their own environments based on these examples.

## Getting started

Generally, this repo is included as part of a complete simulation environment.
However, the libraries can be built directly here as well.
For most users, the following makefile targets will be the most useful:

    make libs_lite;     # minimal set of simulation libraries
    make libs;          # standard libraries
    make libs_bsg;      # additional libs for BSG users

There are also common Makefile targets to maintain the repository:

    make checkout;      # checkout submodules. Should be done before building libs
    make help;          # prints information about documented targets
    make bleach_all;    # wipes the whole repo clean. Use with caution

And some lesser tested, maintenance operations

    make clean;          # cleans up submodule working directory
    make tidy;           # unpatches submodules
    make bleach;         # deinitializes submodules

To build and simulate without building the tools and SDK yourself, download their prebuilt releases
and work in the black-parrot-tools image they're built for (as CI does):

    make deps;                                   # latest black-parrot-tools and black-parrot-sdk releases into work/deps
    make -C docker shell;                        # a shell in the image (see docker/Makefile)
    export BP_TOOLS_INSTALL_DIR=$PWD/work/deps/tools BP_SDK_INSTALL_DIR=$PWD/work/deps/sdk BP_RISCV_DIR=$PWD/work/deps/riscv
    make checkout libs_lite;
    make sim.riscv-tests COSIM=spike;            # what CI runs (COSIM=dromajo|spike|none, CFG=...)

Once you have a BlackParrot environment set up, you can follow the RTL evaluation guide here to
test the core RTL: [Evaluation Guide](docs/eval_guide.md)

## How to contribute

Although information is collected in this repo, it's recommended to look at these [Slides](https://fosdem.org/2020/schedule/event/riscv_blackparrot/attachments/slides/3718/export/events/attachments/riscv_blackparrot/slides/3718/Talk_Slides) for a quick overview of BlackParrot.

We welcome external contributions!
Please join our mailing list at [Google Groups](https://groups.google.com/forum/#!forum/black-parrot), ask questions or just tell us how you're using BlackParrot!
For a smooth contribution experience, take a look at our [Contribution Guide](CONTRIBUTING.md).

## Software development kit
BlackParrot is Linux-capable, so it is possible to run all programs which run on BusyBox. However,
for more targeted benchmarks which don't want O/S management overheads (or the overheads of a long
Linux boot time in simulation!), it is preferable to write for bare-metal. Additionally, some
platform-specific features are only available at the firmware level. Developers looking to write
low-level BlackParrot code, or optimize for the BlackParrot platform should look at our [SDK](https://github.com/black-parrot-sdk/black-parrot-sdk).

## Accelerator Developer Guide

The specific instructions here are outdated; help wanted to resurrect examples and re-document!
~[Accelerator Guide](docs/accelerator_guide.md)~

## Hardware Development Kit
[BlackParrot Subsystems](https://github.com/black-parrot-hdk/black-parrot-subsystems)

## Interface Specification
BlackParrot heavily leverages the [BaseJump STL](https://github.com/bespoke-silicon-group/basejump_stl) library and builds upon many of the hardware design conventions from the corresponding [BSG SystemVerilog Coding Guidelines](https://docs.google.com/document/d/1xA5XUzBtz_D6aSyIBQUwFk_kSUdckrfxa2uzGjMgmCU/edit#) which can aid in understanding how BlackParrot source code works.

BlackParrot is an aggressively modular design: communication between the components is performed over a set of narrow, latency-insensitive interfaces. The interfaces are designed to allow implementations of the various system components to change independently of one another, without worrying about cascading functional or timing effects. Read more about BlackParrot's standardized interfaces here: [Interface Specification](docs/interface_specification.md)

## BedRock Cache Coherence System Guide
The BedRock coherence system maintains cache coherence between the BlackParrot processor cores and
attached coherent accelerators in a BlackParrot multicore system. Please see the
[BedRock Cache Coherence System Guide](docs/bedrock_guide.md) page for more details on the cache
coherence protocol and its implementation in BlackParrot.

## Microarchitecture Guide
[Microarchitecture Guide](docs/microarchitecture_guide.md)

## Platform Guide
[Platform Guide](docs/platform_guide.md)

## Boot Debugging Guide
[Boot Debug Guide](docs/debug_boot.md)

## CAD Backend Guide
A key feature of using BlackParrot is that it has been heavily validated in both silicon and FPGA implementations.  All BlackParrot tapeouts and FPGA environments can be found at [BlackParrot Examples](https://github.com/black-parrot-examples/). Taped out BlackParrot yourself and want to share tips and tricks? Let us know and we can add it to the collection! Looking to implement BlackParrot in a physical system? Take a look at our [CAD Backend Guide](docs/backend_guide.md).

## Continuous Integration
GitHub Actions (`.github/workflows/ci.yml`) builds BlackParrot with Verilator on every pull request (a maintainer approves each run on a pull request from someone without write access), every push to master and weekly, against the latest [black-parrot-tools](https://github.com/black-parrot/black-parrot-tools) and [black-parrot-sdk](https://github.com/black-parrot-sdk/black-parrot-sdk) releases, on Ubuntu 26.04 and RHEL 10. It runs riscv-tests on the unicore with every instruction checked by Dromajo and, separately, by Spike cosimulation. Programs that fail today, each with its tracking issue, are in `ci/known-failing.list`. More suites and configurations will follow.

## Help us out

Our goal with BlackParrot is to bootstrap a community-maintained RISC-V core, and we would love for you to get involved. Here are a few starter projects you could do to get your feet wet! Contact us more for details.

- Our integer divider could be parameterized to iterate faster on smaller numbers. (Note: Currently somebody is working on this.)
- We could use a stream buffer (prefetcher) implementation for our L2 cache.
- Add a parameter to enable / disable FPU logic (including register file, bypass paths, FP divider and FMAC, etc.)
- Improve the mapping to FPGA
  - We use a [portability layer for FPGA](https://github.com/bespoke-silicon-group/basejump_stl/blob/master/hard/ultrascale_plus) that can be optimized, e.g.,
  - Other mappings, such the multiplier to DSP48, could be improved.
  - We have not looked at frequency tuning BP for FPGA at all. The ideal changes would not result in much ASIC/FPGA code bifurcation.
- We always appreciate pull requests to fix bugs in the documentation, or bug reports that instructions don't work correctly.
- The RISC-V GCC compiler has some inefficiencies that we have identified, if you have compiler experience you could raise the benchmark numbers for all RISC-V cores versus other ISA's!
- Our current L2 cache implementation (bsg\_cache) is blocking. We would like a non-blocking implementation that supports the same interface and features as the current one, so that can be a configuration option for BlackParrot. It may even be possible to reuse the current code. Contact us to discuss possible implementation approaches! This is an advanced project, after you have already completed an intermediate project.

## Have us help you out

We're happy to help advise BlackParrot projects, but have limited bandwidth for technical support.
Please read all documentation carefully and follow all user guides. We only officially support Centos 7 and Ubuntu 20.04 so
we cannot troubleshoot environment issues on other OSes. We appreciate PRs to clarify and correct documentation!

Upon finding an issue, the procedure should be:
- Attempt the build in a container using the Docker image in [black-parrot-sim](https://github.com/black-parrot/black-parrot-sim), following all documented instructions. Make sure the issue does not exist solely on your machine.
- After confirming it is not an environment issue, trace the error to the earliest source. For instance, "./simsc not found" means that we should check why simsc is not getting built in an earlier step.
- Search the internet for the root error and attempt solutions from Stack Overflow, EDAboard, or other public forums. Chances are you are not the first to run into it.
- Raise a Github issue with the results of your search. Include the root error, your debugging steps and any proposed solutions.
- Work with maintainers to determine a solution and contribute back to the community by providing the fix.

Due to our open-source nature, we greatly prefer answering questions in the open via
Github issues, so that others can benefit from the knowledge. Please only send personal emails to
maintainers for sensitive academic or commercial opportunities (keeping in mind that this is an
open-source project maintained by energetic but not inexhaustible volunteers).

## Attribution
If used for academic research, please cite:

D. Petrisko, F. Gilani, M. Wyse, D. C. Jung, S. Davidson, P. Gao, C. Zhao, Z. Azad, S. Canakci, B. Veluri, T. Guarino, A. J. Joshi, M. Oskin, M. B. Taylor, ["BlackParrot: An Agile Open Source RISC-V Multicore for Accelerator SoCs"](https://taylor-bsg.github.io/papers/BlackParrot_IEEE_Micro_2020.pdf), in *IEEE Micro Special Issue on Agile and Open-Source Hardware*, July/August, 2020. doi: 10.1109/MM.2020.2996145

