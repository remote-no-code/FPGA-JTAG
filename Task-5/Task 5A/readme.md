# Task 5A — RTL Implementation and Verification

## 1. Overview

Task 5A focuses on implementing and integrating a JTAG-based debug subsystem for a custom single-hart RV32 RISC-V processor.

The objective is to enable an external debugger to communicate with the processor through JTAG, access debug registers, control processor execution, and perform abstract register and memory access operations.

The implementation separates JTAG transport, Debug Module Interface (DMI) communication, debug control, processor integration, and abstract access functionality into modular RTL components.


## 2. Objectives

The main objectives of Task 5A are:

- Implement a JTAG Debug Transport Module (DTM).
- Support communication through the Debug Module Interface (DMI).
- Implement the central RISC-V Debug Module.
- Integrate processor halt, resume, reset, and status-control signals.
- Support abstract access to general-purpose registers and CSRs.
- Implement abstract memory access, including supported subword transactions.
- Handle communication between the JTAG and processor clock domains.
- Integrate the debug subsystem into the processor SoC.
- Develop a testbench for functional verification of the integrated design.

## 3. System Architecture

The debug subsystem follows a layered architecture in which the JTAG transport layer communicates with the Debug Module, which coordinates processor control and abstract access operations.

\<!-- IMAGE 1: Insert the overall Task 5A architecture diagram here. -->

\<p align="center">
&#x20; \<img src="../images/fpga-jtag-architecture.png" alt="Task 5A RISC-V JTAG debug subsystem architecture" width="850">
\</p>

\<p align="center">
&#x20; \<em>Figure 1. Architecture of the JTAG-based RISC-V debug subsystem.\</em>
\</p>

The major functional blocks are:

1. **JTAG DTM:** Receives external JTAG transactions and generates DMI requests.
2. **DMI and CDC:** Transfer debug requests and responses between the relevant clock domains.
3. **Debug Module:** Processes debug commands and manages debug-control registers.
4. **Core Debug Adapter:** Connects generic debug requests to processor-specific control signals.
5. **Abstract Access Unit:** Performs supported register, CSR, and memory access operations.
6. **RISC-V processor and SoC:** Execute instructions and provide the processor and memory interfaces used by the debug subsystem.

The architecture separates transport, debug control, and processor-specific functionality into distinct modules.

## 4. RTL Modules

The implementation is divided into the following major components.

| RTL module                     | Responsibility                                                                                                      |
| ------------------------------ | ------------------------------------------------------------------------------------------------------------------- |
| `riscv.v`                      | Integrates processor execution, debug control, CSR access, memory access, and SoC peripherals.                      |
| `riscv_jtag_dtm.v`             | Implements the JTAG TAP controller, instruction selection, debug transport registers, and DMI transaction handling. |
| `riscv_debug_module_minimal.v` | Implements Debug Module registers, DMI request handling, abstract command control, and processor debug status.      |
| `core_debug_adapter.v`         | Connects Debug Module control requests to the processor's debug interface.                                          |
| `abstract_access_unit.v`       | Handles abstract register, CSR, and memory access commands.                                                         |
| `tb_soc_debug.v`               | Provides a testbench for simulation of the integrated SoC debug functionality.                                      |

The exact source-file paths depend on the repository layout.

## 5. JTAG Debug Transport Module

The JTAG DTM provides the external communication path into the debug subsystem.

Its responsibilities include:

- Managing the JTAG TAP state machine.
- Handling the five-bit Instruction Register.
- Supporting the implemented `IDCODE`, `DTMCS`, `DMI`, and `BYPASS` instructions.
- Shifting instruction and data registers.
- Generating DMI requests and returning responses.
- Tracking outstanding DMI requests to avoid accepting conflicting operations while a request is pending.
- Returning busy responses when the interface cannot accept a new transaction.
- Providing the TAP reset behavior implemented in the RTL.

The DTM separates JTAG communication from processor-specific debug functionality.

## 6. Debug Module and DMI

The Debug Module acts as the central controller for debug operations.

Its responsibilities include:

- Processing DMI read and write transactions.
- Managing debug-control and status registers.
- Controlling the active state of the Debug Module.
- Generating processor halt, resume, and reset requests.
- Managing abstract commands and their completion status.
- Reporting command errors and abstract-access status.
- Coordinating register and memory access through the Abstract Access Unit.

The implementation includes Debug Module registers such as `DMCONTROL`, `DMSTATUS`, `HARTINFO`, `ABSTRACTCS`, `COMMAND`, and the data registers used for abstract access.

The design targets a single-hart RV32 processor.

## 7. Core Debug Integration

The Core Debug Adapter translates Debug Module requests into signals understood by the processor.

The integrated processor debug logic supports the following operations, subject to the implemented RTL behavior:

- Halt the processor.
- Resume execution.
- Request processor reset.
- Track the processor's halted state.
- Support single-step control.
- Read and update the debug program counter (`DPC`).
- Access the debug control and status register (`DCSR`).
- Coordinate debugger access with processor execution and memory activity.

The processor integration also includes hardware-trigger logic for instruction-address matching and load/store watchpoint functionality.

Debug accesses and normal CPU accesses must be coordinated so that debug operations do not unintentionally interfere with processor execution.

## 8. Abstract Access Unit

The Abstract Access Unit (AAU) executes supported debug commands on behalf of the Debug Module.

### 8.1 Register and CSR Access

The AAU provides access to processor registers through the implemented debug interface.

Its functionality includes:

- Selecting a register using the abstract command's register number.
- Reading register values.
- Writing register values.
- Accessing CSRs through the processor's debug CSR interface.
- Returning results through the abstract data registers.

Register transfers use 32-bit data in the current implementation.

### 8.2 Memory Access

The AAU also supports abstract memory access through the SoC memory interface.

The implementation includes:

- Word accesses.
- Halfword accesses.
- Byte accesses.
- Address-alignment checking.
- Subword read extraction and zero extension.
- Subword write-data positioning.
- Post-increment address handling.
- Memory-access size validation.

The SoC generates byte-write masks from the requested access size and address offset. Memory access is coordinated with the processor's halted state.

**Limitations:** Program-buffer execution is not implemented in the current design. Although the `postexec` command bit is decoded, it is ignored.

## 9. Clock-Domain Crossing

JTAG-side communication and processor-side debug operations may use different clock domains.

The design includes clock-domain crossing logic to coordinate debug requests and responses across the relevant interfaces.

The verification plan covers:

- Synchronization of debug control requests.
- Propagation of processor status.
- Generation and delivery of control events.
- DMI request and response handshaking.
- Integration of the CDC logic into the complete debug path.

The exact CDC guarantees should be documented according to the implemented synchronizer and handshake RTL.

## 10. Simulation and Verification

The integrated testbench is `tb_soc_debug.v`.

It exercises the debug subsystem through simulated JTAG and DMI transactions and checks selected processor-control and abstract-access behaviors.

The intended verification coverage includes:

| Test area               | Verification objective                                     |
| ----------------------- | ---------------------------------------------------------- |
| JTAG identification     | Check the IDCODE scan path.                                |
| DMI communication       | Exercise DMI reads, writes, and response handling.         |
| Processor halt          | Check that a halt request reaches the processor.           |
| Debug status            | Read Debug Module status and hart information.             |
| Register access         | Exercise abstract access to processor registers.           |
| Debug PC access         | Check access to the debug program counter.                 |
| Memory access           | Exercise supported abstract memory operations.             |
| Resume and reset        | Exercise processor resume and reset requests.              |
| Abstract command errors | Check selected invalid or unsupported commands.            |
| Access validation       | Exercise unsupported memory sizes and misaligned accesses. |
| CDC integration         | Check communication across the relevant clock domains.     |

### 10.1 Running the Testbench

Use the simulator and source-file list configured for the repository.

For an Icarus Verilog flow, the general command structure is:

```bash
make -B sim
make run
```

Replace `<required_rtl_files>` with the actual RTL dependencies and use the correct paths for your repository.

If the testbench produces a VCD waveform, open it using GTKWave:

```bash
make wave
```

These are generic command templates; use the repository's existing simulation scripts if they define additional include paths, macros, or dependencies.

### 10.2 Waveform Evidence

The following GTKWave waveforms demonstrate the operation of the integrated RISC-V JTAG debug subsystem. The first waveform captures JTAG communication and DMI request/response activity, while the second shows processor halt control and abstract register-access operations.

#### 10.2.1 JTAG and DMI Transaction

\<!-- IMAGE 2: JTAG/DMI transaction waveform. -->

\<p align="center">   \<img src="../images/simulation-waveform.png" alt="GTKWave waveform showing JTAG signals and DMI request and response activity" width="1000"> \</p>

\<p align="center">   \<em>Figure 2. JTAG instruction activity and DMI transactions, including request validity, operation type, address, write data, response status, and returned read data.\</em> \</p>

The waveform includes the following signals:

- `tck`, `tms`, `tdi`, and `tdo` — JTAG communication signals.
- `ir[4:0]` — Selected JTAG instruction.
- `dmi_valid` and `dmi_ready` — DMI request-handshake signals.
- `dmi_op[1:0]` — DMI operation type.
- `dmi_addr[6:0]` — DMI register address.
- `dmi_wdata[31:0]` — DMI write data.
- `dmi_resp[1:0]` — DMI response status.
- `dmi_rdata[31:0]` — DMI read-response data.

Together, these signals help trace JTAG activity and the associated DMI requests and responses.

#### 10.2.2 Processor Halt and Abstract Register Access

\<!-- IMAGE 3: Processor halt and abstract register-access waveform. -->

\<p align="center">   \<img src="../images/abstract-access-waveform.png" alt="GTKWave waveform showing processor halt control and abstract register access" width="1000"> \</p>

\<p align="center">   \<em>Figure 3. Processor halt control, abstract command execution, and register-access activity in the RISC-V debug subsystem.\</em> \</p>

The waveform includes the following signals:

- `halt_req` — Processor halt request.
- `debug_halted` — Indicates the processor's halted state.
- `resume_req` — Resume request.
- `dpc[31:0]` — Debug program counter.
- `command_reg[31:0]` — Abstract command register.
- `busy` — Abstract command execution status.
- `cmderr[2:0]` — Abstract command error status.
- `data0_reg[31:0]` — Abstract data register.
- `debug_reg_addr[4:0]` — Debug register address.
- `debug_reg_read[31:0]` — Register read data.
- `debug_reg_wdata[31:0]` — Register write data.


### 10.3 Simulation Results

\<!-- OPTIONAL IMAGE 3: Insert a screenshot of the actual simulation test results. -->

\<p align="center">   \<img src="../images/simulation-results.png" alt="Simulation test results for the RISC-V debug subsystem" width="850"> \</p>

\<p align="center">   \<em>Figure 3. Simulation test results. \</em> \</p>


## 11. Deliverables

Task 5A covers the following engineering deliverables:

- JTAG DTM RTL.
- Debug Module RTL.
- Core Debug Adapter RTL.
- Abstract Access Unit RTL.
- Processor and SoC debug integration.
- Integrated simulation testbench.
- Simulation logs and relevant waveform evidence.
- RTL architecture documentation.

## 12. Next Stage

Task 5A establishes the RTL foundation for the JTAG-based RISC-V debug subsystem.

The next stage, Task -5B documents FPGA synthesis and programming, external debug-probe setup, and validation of the implemented debug functionality on physical hardware.

