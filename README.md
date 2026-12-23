# FPGA CNN Accelerator for MNIST Digit Classification

A pure RTL SystemVerilog/Verilog CNN accelerator targeting the **AMD Artix-7 AC701 (`xc7a200tfbg676-2`)** FPGA, optimized with **Block RAM streaming**, **line buffers**, and **transposed 5-tap cascaded `DSP48E1` chains**.

Verified **100% bit-for-bit** against a quantization-aware trained (QAT) Python/NumPy reference in **Vivado XSim 2025.2** — including **every intermediate layer** on single-image verification and **all 10,000 MNIST test images** (`100,000 / 100,000` exact FC logits, `0` mismatches, `0` `X`/`Z`, back-to-back with no resets between images) — and fully placed, routed, and timing-closed at **150 MHz**.

---

## Key Highlights

| Metric | Value |
|---|---|
| **Target Device** | Xilinx Artix-7 `xc7a200tfbg676-2` (AC701) |
| **Vivado Version** | Vivado 2025.2 |
| **Clock Frequency** | **150.0 MHz** (`6.667 ns`, `WNS = +0.085 ns`, `0` failing endpoints) |
| **MNIST Test Accuracy** | **95.07%** exact `int8` hardware inference (10,000 test images, 796 params) |
| **Compute Latency** | **20.61 µs** (`3,091` cycles @ 150 MHz) |
| **Throughput** | **48,528 inferences/sec** (compute) · **38,709 inferences/sec** (incl. image load) |
| **Slice LUTs** | **1,459** synth / **1,412** impl (**1.06%** of 133,800) |
| **Slice Registers (FFs)** | **1,010** synth / **1,335** impl (**0.50%** of 267,600) |
| **Block RAM Tiles** | **4.5** (`1 × RAMB36E1 + 7 × RAMB18E1`, **1.23%** of 365) |
| **DSP48E1 Slices** | **148** (**20.00%** of 740) |
| **Bonded IOBs** | **347** (**86.75%** of 400) |
| **Total On-Chip Power** | **0.345 W** (`0.213 W` dynamic, `0.132 W` static) |
| **Energy / Inference** | **7.11 µJ** total (`4.39 µJ` dynamic, compute) |
| **Speedup vs RTX 3050 (b=1)** | **6.0×** faster e2e (`20.61 µs` vs `123.13 µs`) · **5.1×** kernel-only |
| **Speedup vs CPU PyTorch (b=1)** | **51.8×** (`20.61 µs` vs `1,066.80 µs`, i7-13700HX, 16 threads) |
| **Speedup vs CPU NumPy (b=1)** | **7.5×** (`20.61 µs` vs `154.30 µs`) |
| **Speedup vs Pure Python (b=1)** | **5,296×** (exact integer reference, `109.1 ms/img`) |

---

## CNN Architecture

```mermaid
flowchart LR
    IN["Input Image\n28×28×1 (uint8)"] --> C1["Conv2D 1\n3 filters (5×5)\n24×24×3"]
    C1 --> Q1["Shift >>>6 + Bias\nClamp [-128, 127]"]
    Q1 --> P1["MaxPool 2×2\n12×12×3"]
    P1 --> R1["ReLU\n12×12×3 (0..127)"]
    R1 --> C2["Conv2D 2\n3×3 kernels (5×5)\n8×8×3"]
    C2 --> Q2["Shift >>>6 + Bias\nClamp [-128, 127]"]
    Q2 --> P2["MaxPool 2×2\n4×4×3"]
    P2 --> R2["ReLU\n4×4×3 (0..127)"]
    R2 --> FL["Flatten\n48 features"]
    FL --> FC["Fully Connected\n48 → 10 + Bias"]
    FC --> AM["Argmax\nDigit (0–9)"]
```

| Layer | Input Shape | Kernel / Params | Output Shape | Precision |
|---|---|---|---|---|
| **Input** | `28×28×1` | — | `28×28×1` | Unsigned `8-bit` (`0..255`) |
| **Block 1 Conv** | `28×28×1` | `3 × (5×5)` + 3 biases = `78` | `24×24×3` | `9×8 → 22b` DSP, `>>>6 + b1`, clamp `[-128, 127]` |
| **Block 1 MaxPool** | `24×24×3` | `2×2`, stride 2 | `12×12×3` | Signed `8-bit` |
| **Block 1 ReLU** | `12×12×3` | — | `12×12×3` | `0..127` |
| **Block 2 Conv** | `12×12×3` | `3 × 3 × (5×5)` + 3 biases = `228` | `8×8×3` | `9×8 → 24b` DSP, `>>>6 + b2`, clamp `[-128, 127]` |
| **Block 2 MaxPool** | `8×8×3` | `2×2`, stride 2 | `4×4×3` | Signed `8-bit` |
| **Block 2 ReLU** | `4×4×3` | — | `4×4×3` | `0..127` |
| **FC Layer** | `48` | `48 × 10` + 10 biases = `490` | `10` | Signed `32-bit` logits |
| **Argmax** | `10` | — | `digit [3:0]` | `0–9` |
| **Total Parameters** | — | **`796`** | — | `int8` quantized weights & biases |

---

## Hardware System Architecture & BRAM Dataflow

Every intermediate feature map and the input image live inside **Simple Dual-Port Synchronous Block RAMs** (`bram_sdp.sv`) following Vivado UG901 inference rules (`(* ram_style = "block" *)`, 1-cycle synchronous read, no memory reset). All stages communicate over narrow address/data ports — **zero unpacked array ports** exist between modules.

```mermaid
flowchart LR
    EXT["Streaming Input\nimg_we, img_waddr[9:0],\nimg_wdata[7:0]"] --> IMGB["img_bram\n784×8b\n(RAMB18E1)"]

    subgraph B1["Block 1"]
        direction LR
        CL1["conv_layer_1\n4 Line Buffers (28×8b)\n+ 15 DSP48E1 Cascades\n(75 DSPs, 3 filters //)"]
        B1CB["b1_conv_bram\n576×24b packed\n(RAMB36E1)"]
        MP1["max_pooling\n2×2 Signed Max\n(3 ch packed)"]
        B1PB["b1_pool_bram\n144×24b packed\n(RAMB18E1)"]
        RL1["relu\n(3 ch packed)"]
        B1RB["b1_relu_bram\n144×24b packed\n(RAMB18E1)"]
        CL1 --> B1CB --> MP1 --> B1PB --> RL1 --> B1RB
    end

    subgraph B2["Block 2"]
        direction LR
        CC["conv_chunk\n4 Line Buffers (12×24b)\n+ 15 DSP48E1 Cascades\n(75 DSPs, 3 in-ch //)"]
        B2CB["b2_conv_bram\n192×8b\n(RAMB18E1)"]
        MP2["max_pooling_1\n2×2 Signed Max"]
        B2PB["b2_pool_bram\n48×8b\n(RAMB18E1)"]
        RL2["relu_1"]
        B2RB["b2_relu_bram\n48×8b\n(RAMB18E1)"]
        CC --> B2CB --> MP2 --> B2PB --> RL2 --> B2RB
    end

    subgraph FC["Fully Connected"]
        direction LR
        FNN["full_nn\n1 Sequential MAC\n(mac.sv, DSP48E1)"]
        WROM["weight_rom\n480×8b\n(RAMB18E1)"]
        WROM --> FNN
    end

    IMGB --> CL1
    B1RB --> CC
    B2RB --> FNN
    FNN --> OUT["rout[9:0] (32b)\ndigit[3:0], valid"]
```

### Block RAM Utilization Breakdown

| Memory Instance | Logical Size | Packing Format | Primitive | Tiles |
|---|---|---|---:|---:|
| `img_bram` | `784 × 8b` | Unsigned grayscale pixel | `1 × RAMB18E1` | 0.5 |
| `b1_conv_bram` | `576 × 24b` | `{ch2, ch1, ch0}` signed 8-bit | `1 × RAMB36E1` | 1.0 |
| `b1_pool_bram` | `144 × 24b` | `{ch2, ch1, ch0}` signed 8-bit | `1 × RAMB18E1` | 0.5 |
| `b1_relu_bram` | `144 × 24b` | `{ch2, ch1, ch0}` uint7 (`0..127`) | `1 × RAMB18E1` | 0.5 |
| `b2_conv_bram` | `192 × 8b` | Flat `{out_ch[1:0], row[2:0], col[2:0]}` | `1 × RAMB18E1` | 0.5 |
| `b2_pool_bram` | `48 × 8b` | Flat `{ch[1:0], row[1:0], col[1:0]}` | `1 × RAMB18E1` | 0.5 |
| `b2_relu_bram` | `48 × 8b` | Flattened FC input | `1 × RAMB18E1` | 0.5 |
| `full_nn/weight_rom` | `480 × 8b` | Signed 8-bit FC weights | `1 × RAMB18E1` | 0.5 |
| **Total** | | | **`1 × RAMB36E1 + 7 × RAMB18E1`** | **4.5** |

### Why BRAM Optimization Was Critical
In the original design:
- `conv_layer_1` (`3 × 576 × 32b`) stored **55,296 FFs** and created **15 massive 784:1 32-bit combinational muxes**.
- `conv_chunk` (`9 × 64 × 64b`) stored **36,864 FFs** for partial sums plus **192 parallel 3-input 64-bit adders**.
- `top_module` exposed `input [7:0] image [783:0]` directly on FPGA pins (**6,272 IOBs**, overflowing the AC701's 400 IOBs by 16×).

By moving to **packed 24-bit Block RAMs**, **8-bit quantized activations**, **streaming input loading**, and **shift/bit-concat address generation**, Slice LUTs dropped by **99.1%** (`154,226 → 1,412`), FFs dropped by **99.0%** (`132,034 → 1,335`), F7/F8 muxes dropped to **0**, and Bonded IOBs dropped from **6,599 → 347** (fitting cleanly on AC701).

---

## Line Buffer & Transposed Cascaded `DSP48E1` Architecture

Instead of reading every overlapping `5×5` patch 25 times from BRAM (an 18.4× read redundancy), each convolution block reads **every input pixel only once** (`1 pixel/cycle`) into **4 shift-register line buffers** (`lb0..lb3`) holding the previous 4 rows.

All 5 rows (`lb3[c], lb2[c], lb1[c], lb0[c], new_pixel`) feed directly into **5-tap transposed `DSP48E1` cascades** (`P = PCIN + A × B`):

```mermaid
flowchart LR
    PX["row_pix[r]\n(1 px/cycle,\nbroadcast)"] --> D0["DSP 0\nA × w0\nPREG: p_0"]
    PX --> D1["DSP 1\nPCIN + A × w1\nPREG: p_1"]
    PX --> D2["DSP 2\nPCIN + A × w2\nPREG: p_2"]
    PX --> D3["DSP 3\nPCIN + A × w3\nPREG: p_3"]
    PX --> D4["DSP 4\nPCIN + A × w4\nPREG: p_4"]

    D0 -- "PCOUT → PCIN" --> D1
    D1 -- "PCOUT → PCIN" --> D2
    D2 -- "PCOUT → PCIN" --> D3
    D3 -- "PCOUT → PCIN" --> D4
    D4 --> RS["rsum[r]\n(1 row sum / cycle)"]
```

### Why Transposed FIR Needs No Flushing & No Weight Switching
All 5 DSPs keep their **fixed** weights forever (`w0..w4`), and the **same** newest pixel `p[c]` is broadcast to all 5 simultaneously. `DSP 0` has no `PCIN` feedback — it naturally overwrites itself with `p[c] × w0` every cycle, starting a brand-new 5-tap dot product while 4 earlier dot products keep marching down `DSP 1 → DSP 2 → DSP 3 → DSP 4`:

| Cycle | Input `p[c]` | `p_0` (`p[c]·w0`) | `p_1` (`p_0 + p[c]·w1`) | `p_2` (`p_1 + p[c]·w2`) | `p_3` (`p_2 + p[c]·w3`) | `p_4` (Row Sum Output) |
|---|---|---|---|---|---|---|
| `t=0` | `p0` | `p0·w0` | *(old)* | *(old)* | *(old)* | *(masked)* |
| `t=1` | `p1` | `p1·w0` | `p0·w0 + p1·w1` | *(old)* | *(old)* | *(masked)* |
| `t=2` | `p2` | `p2·w0` | `p1·w0 + p2·w1` | `p0..p2` | *(old)* | *(masked)* |
| `t=3` | `p3` | `p3·w0` | `p2·w0 + p3·w1` | `p1..p3` | `p0..p3` | *(masked)* |
| `t=4` | `p4` | `p4·w0` | `p3·w0 + p4·w1` | `p2..p4` | `p1..p4` | **`p0·w0+p1·w1+p2·w2+p3·w3+p4·w4`** |
| `t=5` | `p5` | `p5·w0` | `p4·w0 + p5·w1` | `p3..p5` | `p2..p5` | **`p1·w0+p2·w1+p3·w2+p4·w3+p5·w4`** |

- Row wrap-around at `c = 0..3` is masked cleanly with `if (pix_r >= 4 && pix_c >= 4)`.
- **Throughput:** **1 complete output pixel per clock cycle** (for every valid column `c ≥ 4`).
- **Block 1 (`conv_layer_1.sv`):** `3 filters × 5 rows = 15` cascades (**75 DSPs**).
- **Block 2 (`conv_chunk.sv`):** `3 input channels × 5 rows = 15` cascades (**75 DSPs**), switching weights once per 144-cycle `out_ch` sweep (`0, 1, 2`).
- **Eliminated registers:** `win[4:0][4:0]`, `prod[24:0]`, and `row[4:0]` are completely gone — folded straight into the `DSP48E1` `PREG` registers!

---

## Timing Closure at 150 MHz

The final routed critical path met **150.0 MHz (`6.667 ns`)** with **0 failing endpoints**:

```text
Setup (WNS):  +0.085 ns  (TNS = 0.000 ns, 0 / 11,505 failing endpoints)
Hold  (WHS):  +0.068 ns  (THS = 0.000 ns, 0 / 11,505 failing endpoints)
Pulse (WPWS): +2.203 ns  (TPWS = 0.000 ns)
```

During timing closure, the initial single-cycle 5-input row reduction (`acc <= rsum[0]+rsum[1]+rsum[2]+rsum[3]+rsum[4]`) missed `150 MHz` by **`-0.428 ns`** because Vivado placed two back-to-back DSP48E1 adders across distant columns (`3.433 ns` routing alone). Fixing it took two clean changes (costing only **+4 clock cycles** total):
1. **2-stage reduction:** `acc_a <= rsum[0] + rsum[1]`, `acc_b <= rsum[2] + rsum[3] + rsum[4]`, then `acc <= acc_a + acc_b`.
2. **Keep tiny final sums local:** Added `(* use_dsp = "no" *)` on `acc_a`, `acc_b`, and `acc` so those 22–24 bit adds use fast adjacent slice `CARRY4` logic while all multiply-accumulate cascades stay locked in `DSP48E1` slices (`(* use_dsp = "yes" *)`).

---

## Quantization & Fixed-Point Arithmetic

Training and hardware share identical integer arithmetic via **Quantization-Aware Training (QAT)** with a Straight-Through Estimator (STE) in [train_quantize_verify.py](train_quantize_verify.py):

- **Activation scale:** $S_a = 128$ (`uint8` input `[0..255]` → `x_f = x_q / 128.0`; clamped conv outputs `[-128..127]`)
- **Weight scale:** $S_w = 64$ (`int8` weights `[-128..127]` → `w_f = w_q / 64.0`)
- **Exact hardware scaling match:**
  ```math
  y_q = \text{clamp}_{[-128, 127]}\!\left(\left(\sum x_q \cdot w_q \gg 6\right) + b_q\right) \approx \text{round}\!\left(\left(\sum x_f \cdot w_f + b_f\right) \cdot 128\right)
  ```
- **Bit widths (zero overflow guaranteed):**
  - Product (`9b signed × 8b signed`): `signed [16:0]` (max `±32,640`)
  - 5-tap row sum: `signed [21:0]` (max `±163,200`)
  - 25-tap filter sum: `signed [21:0]` (max `±816,000`)
  - 75-tap multi-channel sum (Block 2): `signed [23:0]` (max `±2,448,000`)
  - FC accumulator: `signed [31:0]` (max `±780,288`)

### QAT Training Curve (Full 60k Train / 10k Test MNIST)

```text
Epoch  1/8 | loss=0.5682 | exact int8 test acc=92.02%
Epoch  2/8 | loss=0.2481 | exact int8 test acc=92.53%
Epoch  3/8 | loss=0.2081 | exact int8 test acc=94.22%
Epoch  4/8 | loss=0.1892 | exact int8 test acc=94.80%
Epoch  5/8 | loss=0.1805 | exact int8 test acc=95.03%
Epoch  6/8 | loss=0.1762 | exact int8 test acc=94.39%
Epoch  7/8 | loss=0.1742 | exact int8 test acc=95.16%
Epoch  8/8 | loss=0.1767 | exact int8 test acc=95.07%
```

---

## Optimization Journey & Final Results

### Architecture Evolution (`xc7a200tfbg676-2`, Vivado 2025.2)

| Version | Slice LUTs | Slice FFs | BRAM Tiles | DSP48E1 | Bonded IOB | Compute Cycles | Latency | Status |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| 1. Original Baseline | `154,226` (114.6%) | `132,034` (49.1%) | `0.5` | `141` | `6,599` (1,650%) | `~7,400` | `~74 µs` (sim) | Failed `place_design` (`UTLZ-1`) |
| 2. Sequential BRAM (1 px/cycle) | `1,658` / `1,649` | `734` / `1,057` | `7.5` | `0` | `347` | `22,596` | `225.96 µs` @ 100 MHz | Routed OK |
| 3. Line Buffer + 5×5 Window (LUT mult) | `6,898` | `3,950` | `4.5` | `0` | `347` | `~3,094` | `24.75 µs` @ 125 MHz | `WNS = -4.183 ns` |
| 4. Transposed DSP Cascade (1-stage sum) | `1,074` | `593` | `4.5` | `160` | `347` | `~3,087` | `20.58 µs` @ 150 MHz | `WNS = -0.428 ns` |
| **5. Final (DSP Cascade + 2-stage sum)** | **`1,459` / `1,412`** | **`1,010` / `1,335`** | **`4.5`** | **`148`** | **`347`** | **`3,091`** | **`20.61 µs` @ 150 MHz** | **MET (`WNS = +0.085 ns`)** |

*(LUT / FF columns show Synthesis / Post-Place counts where available.)*

### Final Latency & Power Breakdown (`150 MHz`, `6.667 ns`)

| Metric | Measured Value |
|---|---:|
| **Compute Latency** (`inp_valid → valid`) | **`20.61 µs`** (`3,091` cycles) |
| **End-to-End Latency** (incl. `784`-cycle image load) | **`25.83 µs`** (`3,875` cycles) |
| **Compute Throughput** | **`48,528` inferences/sec** |
| **End-to-End Throughput** | **`38,709` inferences/sec** |
| **Total On-Chip Power** | **`0.345 W`** (`0.213 W` dynamic, `0.132 W` static) |
| **Energy / Inference (Compute)** | **`7.11 µJ`** total (`4.39 µJ` dynamic) |

### FPGA vs CPU vs GPU Multi-Batch Benchmark (Exact Same Quantized Model)

All three platforms were benchmarked on the **exact same 796-parameter CNN and `.mem` weights** (verified `FC` logits match exactly on FPGA, CPU, and GPU):

- **FPGA:** Artix-7 `xc7a200tfbg676-2` @ `150 MHz` (`0.345 W` total on-chip power, Vivado report)
- **CPU:** `13th Gen Intel Core i7-13700HX` (16 PyTorch threads, `NumPy` exact-int, and pure Python exact-int)
- **GPU:** `NVIDIA GeForce RTX 3050 6GB Laptop GPU` (`PyTorch 2.16.0+cu132`, Driver `595.112.07`, `60 W` TDP / `3 W` idle)

#### Per-Image Latency (`µs / image`)

| Batch Size | FPGA Compute | FPGA E2E *(incl. load)* | CPU PyTorch (16t) | CPU NumPy | GPU Kernel-Only | GPU E2E *(incl. PCIe)* | Faster (FPGA comp vs GPU e2e) |
|---:|---:|---:|---:|---:|---:|---:|---|
| **1** | **`20.61`** | **`25.83`** | `1,066.80` | `154.30` | `105.96` | `123.13` | **FPGA 6.0× faster** |
| 8 | `20.61` | `25.83` | `107.03` | `70.87` | `12.43` | `15.68` | GPU 1.3× faster |
| 32 | `20.61` | `25.83` | `18.40` | `64.26` | `3.13` | `4.35` | GPU 4.7× faster |
| 64 | `20.61` | `25.83` | `8.40` | `62.50` | `1.61` | `2.64` | GPU 7.8× faster |
| 128 | `20.61` | `25.83` | `7.81` | `66.18` | `0.92` | `1.59` | GPU 12.9× faster |
| 256 | `20.61` | `25.83` | `3.85` | `72.22` | `1.17` | `1.80` | GPU 11.5× faster |
| 1,024 | `20.61` | `25.83` | `3.33` | `82.87` | `0.99` | `1.36` | GPU 15.2× faster |
| 10,000 | `20.61` | `25.83` | `7.72` | `210.48` | `0.94` | `1.33` | GPU 15.5× faster |

*(Pure-Python exact-integer loop reference at `batch=1`: **`109,144 µs/img`** / `9.2 img/s` → FPGA is **`5,296×` faster**.)*

#### Total Batch Time (`ms`) & Throughput (`img/s`)

| Batch Size | FPGA Compute (ms) | CPU PyTorch (ms) | CPU NumPy (ms) | GPU Kernel (ms) | GPU E2E (ms) | GPU E2E Throughput |
|---:|---:|---:|---:|---:|---:|---:|
| **1** | **`0.021`** | `1.067` | `0.154` | `0.106` | `0.123` | `8,121 img/s` *(FPGA: **48,528**)* |
| 8 | `0.165` | `0.856` | `0.567` | `0.099` | `0.125` | `63,792 img/s` |
| 32 | `0.659` | `0.589` | `2.056` | `0.100` | `0.139` | `229,834 img/s` |
| 64 | `1.319` | `0.538` | `4.000` | `0.103` | `0.169` | `379,129 img/s` |
| 128 | `2.638` | `0.999` | `8.472` | `0.118` | `0.204` | `627,575 img/s` |
| 256 | `5.275` | `0.985` | `18.488` | `0.300` | `0.460` | `556,169 img/s` |
| 1,024 | `21.101` | `3.413` | `84.862` | `1.015` | `1.388` | `737,958 img/s` |
| 10,000 | `206.067` | `77.201` | `2,104.817` | `9.362` | `13.271` | `753,527 img/s` |

#### Key Takeaway
- **At `batch = 1` (real-time / streaming inference):** The FPGA dominates **both** CPU and GPU — **`20.61 µs`** deterministic compute latency (`25.83 µs` incl. BRAM image load), **`6.0×` faster** than RTX 3050 end-to-end (`123.13 µs`), **`5.1×` faster** than RTX 3050 kernel-only (`105.96 µs`), and **`51.8×` faster** than PyTorch CPU (`1,066.80 µs`). The GPU stays completely launch-overhead bound (`~100 µs/batch`) from `batch = 1` through `64`.
- **At `batch ≥ 8` (offline / batched throughput):** The RTX 3050 amortizes CUDA launch overhead across the batch, peaking at **`753,527 img/s`** (`1.33 µs/img` e2e) at `batch = 10,000` — **`15.5×` faster** than this single-instance FPGA core (which uses only **`1.06%` LUTs / `20%` DSPs** and could easily be replicated or batched on-chip).
- **Power efficiency:** The FPGA draws **`0.345 W`** total on-chip (`7.11 µJ/img` compute), orders of magnitude lower power than a `60 W` TDP laptop GPU or multi-core x86 CPU.

---

## Layer-by-Layer Verification

Every single intermediate tensor in Vivado XSim matches the Python exact integer reference **100% bit-for-bit** (`test_idx = 0`, true label = `7`):

```text
==========================================================
LAYER-BY-LAYER CROSS-CHECK: PYTHON (int) vs VIVADO XSIM
==========================================================
  BLOCK 1 CONV   0 (24x24) : PASS
  BLOCK 1 CONV   1 (24x24) : PASS
  BLOCK 1 CONV   2 (24x24) : PASS
  BLOCK 1 POOL   0 (12x12) : PASS
  BLOCK 1 POOL   1 (12x12) : PASS
  BLOCK 1 POOL   2 (12x12) : PASS
  BLOCK 1 FILTER 0 (12x12) : PASS
  BLOCK 1 FILTER 1 (12x12) : PASS
  BLOCK 1 FILTER 2 (12x12) : PASS
  BLOCK 2 CONV   0 ( 8x 8) : PASS
  BLOCK 2 CONV   1 ( 8x 8) : PASS
  BLOCK 2 CONV   2 ( 8x 8) : PASS
  BLOCK 2 POOL   0 ( 4x 4) : PASS
  BLOCK 2 POOL   1 ( 4x 4) : PASS
  BLOCK 2 POOL   2 ( 4x 4) : PASS
  BLOCK 2 FILTER 0 ( 4x 4) : PASS
  BLOCK 2 FILTER 1 ( 4x 4) : PASS
  BLOCK 2 FILTER 2 ( 4x 4) : PASS
  FC Logits     (  10  )   : PASS
  Predicted Digit          : PASS (XSim=7, Python=7)
----------------------------------------------------------
  FC Logits (Python) : [-73349, -29739, 4949, -3133, -67971, -22021, -138507, 84035, -722, 856]
  FC Logits (XSim)   : [-73349, -29739, 4949, -3133, -67971, -22021, -138507, 84035, -722, 856]
==========================================================
OVERALL RESULT: ALL LAYERS MATCH 100% BIT-FOR-BIT!
```

### Full 10,000-Image MNIST Test Set Verification in Vivado XSim

All **10,000 real MNIST test images** were streamed back-to-back through `top_module` in a single XSim session (`62.8 s`, **zero resets between images**) and checked against the exact integer Python reference:

```text
  Images completed (no reset!) : 10,000 / 10,000
  Images with X / Z values     : 0
  Exact logit mismatches       : 0 / 100,000
  Predicted digit mismatches   : 0 / 10,000
  RTL accuracy vs true labels  : 95.07% (9,507 / 10,000)
  Python acc vs true labels    : 95.07% (9,507 / 10,000)
```

| Digit | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | **Overall** |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Correct / Total | `960/980` | `1118/1135` | `988/1032` | `950/1010` | `942/982` | `839/892` | `923/958` | `967/1028` | `885/974` | `935/1009` | **`9,507/10,000`** |
| Accuracy | `98.0%` | `98.5%` | `95.7%` | `94.1%` | `95.9%` | `94.1%` | `96.3%` | `94.1%` | `90.9%` | `92.7%` | **`95.07%`** |

---

## Pre-Existing RTL Bugs Caught & Fixed

While building the cycle-accurate reference and cross-checking against XSim, several latent bugs in the original RTL were fixed:
1. `conv2d_faster.sv` skipped kernel row 0 and double-counted row 4.
2. `conv_chunk_base.sv` produced `X` at `op=0`, skipped weight `[0]`, and double-counted weight `[24]`.
3. `max_pooling.sv` and `max_pooling_1.sv` had a broken 4-input max check for `ip_2`, and `max_pooling_1.sv` looped to `64`/`7` instead of `16`/`3`.
4. `top_module.sv` had `output [2:0] digit`, which could not represent digits `8` or `9` (widened to `[3:0]`).
5. Fixed Verilog unsigned-concatenation sign bug where `{{24{bias[7]}}, bias}` forced sibling `+` and `>>>` operators to be unsigned.

---

## Project Structure

```text
cnn_accelerator_2/
├── cnn_accelerator_2.xpr                  # Vivado 2025.2 project
├── train_quantize_verify.py               # QAT training, int8 .mem export, XSim cross-checker
├── cnn_accelerator_2.srcs/
│   ├── constrs_1/new/
│   │   └── timing.xdc                     # 150 MHz clock constraint (6.667 ns)
│   ├── sources_1/new/
│   │   ├── top_module.sv                  # Streaming BRAM input + pipeline + argmax
│   │   ├── bram_sdp.sv                    # Simple dual-port Block RAM wrapper
│   │   ├── rom_sync.sv                    # Single-port Block ROM wrapper (used by full_nn)
│   │   ├── rom_3ch_sync.sv                # Legacy 3-kernel packed ROM (unused after DSP cascade)
│   │   ├── block_1.sv                     # Conv1 + Pool1 + ReLU1 with packed 24b BRAMs
│   │   ├── conv_layer_1.sv                # Line buffers + 15 transposed DSP48E1 cascades
│   │   ├── max_pooling.sv                 # BRAM-streaming 2×2 max pool (3 ch packed)
│   │   ├── relu.sv                        # BRAM-streaming ReLU (3 ch packed)
│   │   ├── block_2.sv                     # Conv2 + Pool2 + ReLU2 with 8b BRAMs
│   │   ├── conv_chunk.sv                  # Line buffers + 15 transposed DSP48E1 cascades
│   │   ├── max_pooling_1.sv               # BRAM-streaming 2×2 max pool (4×4×3)
│   │   ├── relu_1.sv                      # BRAM-streaming ReLU (48×8b)
│   │   ├── full_nn.sv                     # Sequential 48→10 FC layer + 480×8b Block ROM
│   │   ├── mac.sv                         # Narrow 9×8→32b DSP48E1 MAC (used by full_nn)
│   │   └── *.mem                          # 17 hex weight, bias, and test image files
│   └── sim_1/new/
│       └── top_module_tb.sv               # Streams image into BRAM & dumps every layer
└── Waveforms/
    └── waveform_0.png
```

*Legacy files (`conv2d.sv`, `conv2d_faster.sv`, `conv_chunk_base.sv`, and old sub-block testbenches) remain in the directory as `AutoDisabled` in the `.xpr` for reference.*

---

## How to Run

### 1. Train, Quantize, Export `.mem`, and Cross-Check with XSim
Requires Python 3 + `numpy` (MNIST downloads automatically and caches to `mnist_data/`):
```bash
python3 cnn_accelerator_2/train_quantize_verify.py \
  --epochs 8 --test-idx 0 \
  --vivado-bin /opt/2025.2/Vivado/bin
```

To cross-check existing `.mem` files without retraining:
```bash
python3 cnn_accelerator_2/train_quantize_verify.py \
  --no-train --vivado-bin /opt/2025.2/Vivado/bin
```

### 2. Synthesize & Implement in Vivado 2025.2
1. Open `cnn_accelerator_2/cnn_accelerator_2.xpr` in Vivado.
2. Run **Behavioral Simulation** (`top_module_tb`) to inspect all layer outputs.
3. Run **Run Synthesis** (`synth_1`) → **Run Implementation** (`impl_1`).
4. Check `Report Utilization` (`4.5` BRAM tiles, `148` DSP48E1s, `~1,412` LUTs) and `Report Timing Summary` (`WNS = +0.085 ns` @ `150 MHz`).

---

## Waveforms

![Waveform](./Waveforms/waveform_0.png)

---

**Repository:** <https://github.com/spak1235/CNN_accelerator>
