# Task 5B — FPGA Hardware Validation

## 1. Overview

Task 5B focuses on validating the custom RISC-V JTAG debug subsystem on physical FPGA hardware.

The design is deployed on the **VSDSquadron FPGA Mini**, featuring the Lattice iCE40UP5K FPGA, and is accessed using the **Ashling Opella-LD JTAG debug probe**.

The hardware-debugging workflow uses the Ashling RiscFree SDK and GDB server to communicate with the processor through the JTAG Debug Transport Module (DTM), Debug Module (DM), and Debug Module Interface (DMI).

The objectives are to program the FPGA, establish a debugging connection, detect the RISC-V hart, and validate processor halt, resume, breakpoint, and memory-inspection operations.

This task builds on the RTL implementation and simulation work documented in Task 5A.

## 2. Objectives

- Build and flash the FPGA design onto the VSDSquadron FPGA Mini.
- Establish a JTAG connection using the Ashling Opella-LD probe.
- Detect the target RISC-V hart.
- Halt and resume processor execution.
- Configure and validate breakpoint behavior.
- Inspect target memory through the debugger.
- Document FPGA resource utilization and timing results.
- Provide evidence of hardware debugging using Ashling RiscFree.

## 3. Hardware and Software Requirements

### Hardware

| Component       | Description                   |
| --------------- | ----------------------------- |
| FPGA board      | VSDSquadron FPGA Mini         |
| FPGA device     | Lattice iCE40UP5K             |
| Debug probe     | Ashling Opella-LD             |
| Host computer   | Linux development environment |
| Debug interface | JTAG                          |

### Software

- Yosys for RTL synthesis.
- nextpnr-ice40 for FPGA place-and-route and timing analysis.
- IceStorm tools for FPGA bitstream generation and programming.
- Ashling RiscFree SDK or the Ashling RiscFree VS Code extension.
- Ashling GDB server and the appropriate target-debugging configuration.
- RISC-V firmware and the project build environment.

## 4. FPGA Build and Programming

Before starting hardware debugging, the FPGA design was built and flashed onto the VSDSquadron FPGA Mini.

From the project directory, the following commands were used:

```bash
make build
make flash
```

### 4.1 Build

The `make build` command runs the configured FPGA build flow. This generates the programming image required to deploy the design onto the target FPGA.

The build flow includes the relevant synthesis and implementation steps configured by the project.

### 4.2 Flash

After a successful build, `make flash` programs the generated FPGA image onto the VSDSquadron FPGA Mini.

Once programming is complete, the custom RISC-V SoC and its integrated JTAG debug subsystem can be accessed through the board's JTAG interface.

The exact behavior of these targets depends on the project Makefile and its configuration.

### 4.3 FPGA Resource Utilization and Timing

Resource utilization and timing reports are useful evidence that the design was implemented for the target FPGA.

The synthesis and place-and-route logs should be inspected for:

- Logic-cell utilization.
- Block RAM utilization.
- Global clock resources.
- I/O utilization.
- Achieved timing or maximum operating frequency, when reported.
- Timing constraints and any reported violations.

<!-- IMAGE: FPGA utilization report -->

<p align="center">   <img src="images/utilisaton-report.png" alt="Yosys and nextpnr FPGA resource utilization report" width="900"> </p>

<p align="center">   <em>Figure 1. FPGA resource utilization reported by the implementation flow.</em> </p>

<!-- IMAGE: Timing report -->

<p align="center">
&#x20; <img src="images/timing.png" alt="FPGA implementation timing report" width="900">
</p>

<p align="center">
&#x20; <em>Figure 2. Timing results reported by the FPGA implementation flow.</em>
</p>


## 5. Hardware Setup

The VSDSquadron FPGA Mini hosts the custom RISC-V SoC and its integrated JTAG debug subsystem.

The Ashling Opella-LD probe connects the host computer to the FPGA's JTAG interface, allowing the debugger to communicate with the target processor.

The four primary JTAG signals are:

- **TCK:** JTAG clock.
- **TMS:** TAP controller state-control signal.
- **TDI:** Serial data input.
- **TDO:** Serial data output.

<!-- IMAGE: Physical hardware setup -->

<p align="center">   <img src="images/hardware-setup.jpeg" alt="VSDSquadron FPGA Mini connected to the Ashling Opella-LD debug probe" width="900"> </p>

<p align="center">   <em>Figure 3. Physical hardware setup for debugging the FPGA-based RISC-V processor.</em> </p>

## 6. Debugger Connection

After flashing the FPGA, the Ashling debugging environment was used to connect to the target through the Opella-LD probe.

The GDB server initialized the connection and reported an active RV32 target over JTAG at 0.50 MHz.

The debugger's console also reported:

- One active RV32 hart.
- Debug specification version 0.13.
- Two available hardware breakpoints.
- Two data registers.
- Abstract memory access support.
- CSR and floating-point register access through abstract commands.

These messages establish the connection and document the capabilities reported by the debugging environment.

## 7. Hardware Validation

### 7.1 RISC-V Hart Detection

The Ashling GDB server successfully connected to the FPGA target through the Opella-LD probe.

The console reported one active RV32 hart and indicated that the processor was halted.

<!-- IMAGE: GDB server and hart detection -->

<p align="center">
&#x20; <img src="images/GDB-server.png" alt="Ashling GDB server connection and RISC-V hart detection" width="1000">
</p>

<p align="center">
&#x20; <em>Figure 4. GDB server output showing the JTAG connection, detected RV32 hart, and reported debug capabilities.</em>
</p>

**Result:** The debugger established communication with the target and detected the RISC-V hart.

### 7.2 Processor Halt

The halt operation stops normal processor execution so that the debugger can inspect the processor state.

During hardware debugging, the target was suspended while executing the `led_blinky.c` firmware. The RiscFree Debug view showed the processor stopped inside the `delay()` function.

<!-- IMAGE: Processor halted -->

<p align="center">
&#x20; <img src="images/suspended.png" alt="RiscFree showing the RISC-V processor suspended during LED blink firmware execution" width="1000">
</p>

<p align="center">
&#x20; <em>Figure 5. Processor execution suspended during the LED blink firmware.</em>
</p>

**Result:** The captured debugger state demonstrates that processor execution can be suspended for inspection.

### 7.3 Processor Resume

The resume operation allows the processor to continue executing firmware after being halted.

The RiscFree Debug view showed the target in the running state following debugger control.

<!-- IMAGE: Processor running -->

<p align="center">   <img src="images/running.png" alt="RiscFree showing the RISC-V hart in the running state" width="1000"> </p>

<p align="center">   <em>Figure 6. RISC-V processor running firmware after a debugger resume operation.</em> </p>

**Result:** The debugger reported the target in the running state.

### 7.4 Breakpoint Validation

A breakpoint allows the debugger to interrupt program execution when a configured instruction address is reached.

A breakpoint was added at `main()` in `led_blinky.c`, line 27. The debugger console reported:

```text
Breakpoint 5, main() at firmware/led_blinky.c:27
```

The first screenshot documents the breakpoint configuration. The second shows the processor suspended at the corresponding source location.

<!-- IMAGE: Breakpoint configuration -->

<p align="center">   <img src="images/breakpoint_added.png" alt="Breakpoint configured at main in led_blinky.c line 27" width="1000"> </p>

<p align="center">   <em>Figure 7. Breakpoint configured at line 27 of the LED blink firmware.</em> </p>

<!-- IMAGE: Processor stopped at the breakpoint location -->

<p align="center">   <img src="images/stopped-at-red.png" alt="RiscFree showing the processor suspended at the breakpoint source location" width="1000"> </p>

<p align="center">   <em>Figure 8. Processor suspended at the breakpoint source location.</em> </p>

**Result:** The screenshots document breakpoint configuration and the processor stopping at the corresponding source location.

### 7.5 Memory Access

The RiscFree Memory view displays target memory contents in hexadecimal format, organized by address and word position.

The captured screenshot shows populated memory entries beginning at address `0x00000000`.

<!-- IMAGE: Memory view -->

<p align="center">
&#x20; <img src="images/memory.png" alt="RiscFree Memory view showing target memory contents" width="900">
</p>

<p align="center">
&#x20; <em>Figure 9. Target memory contents displayed in the RiscFree Memory view.</em>
</p>

**Result:** The screenshot demonstrates memory inspection through the debugging environment. It does not, by itself, establish that memory writes were tested.

### 7.6 Register and Processor-State Inspection

The debugger's Registers view exposes processor state while execution is suspended.

The captured screenshot includes the program counter (`PC`), debug program counter (`DPC`), and other register values.

<!-- OPTIONAL IMAGE: Register inspection -->

<p align="center">   <img src="images/step_into_0.png" alt="RiscFree showing PC, DPC, and register values while the target is suspended" width="1000"> </p>

<p align="center">   <em>Figure 10. Processor register and debug-state inspection in RiscFree.</em> </p>

**Result:** The screenshot documents register and processor-state visibility through the debugger.

## 8. Using Ashling RiscFree in Visual Studio Code

The hardware screenshots in this task were captured using the Ashling RiscFree SDK, a licensed debugging environment.

Ashling also provides **RiscFree for Visual Studio Code**, which integrates project management, builds, SDK management, and debugging into VS Code.

Install the extension from a terminal using:

```bash
code --install-extension Ashling.riscfree-vscode
```

Alternatively, open the VS Code Extensions view, search for **Ashling RiscFree**, and install the extension published by Ashling.

### 8.1 General Setup Workflow

After installing the extension:

1. Open VS Code and select the Ashling icon in the Activity Bar.
2. Open the SDK Manager and install an SDK compatible with the target and host operating system.
3. Open the existing project folder or import a supported example project.
4. Select the appropriate SDK for the project.
5. Build the firmware and confirm that the required executable is available.
6. Create a suitable debug configuration.
7. Configure the debug probe and target settings.
8. Start the debugging session.
9. Use the debugging toolbar to halt, resume, and control execution.
10. Inspect registers, memory, and breakpoints through the available debugger views.

Official resources:

- [Ashling RiscFree VS Code documentation](https://docs.ashling.com/vscode/)
- [Installation instructions](https://docs.ashling.com/vscode/install/)
- [Quick-start guide](https://docs.ashling.com/vscode/quick-start/)
- [Hardware and program debugging guide](https://docs.ashling.com/vscode/debug/)
- [VS Code extension on the Visual Studio Marketplace](https://marketplace.visualstudio.com/items?itemName=Ashling.riscfree-vscode)

## 9. Conclusion

Task 5B documents the physical hardware-validation workflow for the custom RISC-V JTAG debug subsystem using the VSDSquadron FPGA Mini and Ashling Opella-LD probe.

The FPGA was built and flashed before debugging. The captured evidence covers target detection, processor halt and resume, breakpoint debugging, memory inspection, and processor-state inspection through Ashling RiscFree.

The README also identifies the Ashling RiscFree VS Code extension as an alternative development interface, with setup and licensing requirements determined by the chosen target configuration.

Together with Task 5A, which documents RTL implementation and simulation, this task records the progression from design verification to debugging on physical FPGA hardware.
