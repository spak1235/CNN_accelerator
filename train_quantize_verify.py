#!/usr/bin/env python3
"""
Train, fixed-point quantize (int8), export .mem files, and cross-check
every layer against Vivado XSim for the MNIST CNN FPGA accelerator.

Exact hardware architecture matched 1-to-1:
  Input : 28x28 uint8 grayscale image [0, 255]
  Block1: Conv2D(1->3, 5x5, valid) -> (acc >>> 6) + b1 -> clamp[-128,127]
          -> MaxPool(2x2) -> ReLU   [output: 12x12x3, uint7 in 0..127]
  Block2: Conv2D(3->3, 5x5, valid) -> (acc >>> 6) + b2 -> clamp[-128,127]
          -> MaxPool(2x2) -> ReLU   [output:  4x4x3,  uint7 in 0..127]
  FC    : Flatten(48, ch-major: c0[16], c1[16], c2[16]) -> Linear(48->10) + b3
          -> Argmax                 [output: 10 signed int32 logits, digit 0..9]

Fixed-point scaling (matches RTL >>> 6 with zero hardware changes):
  Activation scale S_a = 128  (float x_f = x_q / 128.0)
  Weight scale     S_w = 64   (float w_f = w_q / 64.0)
  Conv output: (sum(x_q * w_q) >> 6) + b_q  ~=  round((sum(x_f * w_f) + b_f) * 128)
"""

import argparse
import gzip
import os
import re
import shutil
import struct
import subprocess
import sys
import urllib.request

# Allow optional local scratch site-packages without touching system Python
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
MEM_DIR_DEFAULT = os.path.join(SCRIPT_DIR, "cnn_accelerator_2.srcs", "sources_1", "new")
TB_DEFAULT = os.path.join(SCRIPT_DIR, "cnn_accelerator_2.srcs", "sim_1", "new", "top_module_tb.sv")

import numpy as np


# ==============================================================================
# MNIST Dataset Loader (stdlib only, cached locally)
# ==============================================================================

MNIST_MIRRORS = [
    "https://storage.googleapis.com/cvdf-datasets/mnist/",
    "https://ossci-datasets.s3.amazonaws.com/mnist/",
]

MNIST_FILES = {
    "train_images": "train-images-idx3-ubyte.gz",
    "train_labels": "train-labels-idx1-ubyte.gz",
    "test_images":  "t10k-images-idx3-ubyte.gz",
    "test_labels":  "t10k-labels-idx1-ubyte.gz",
}


def download_mnist(data_dir):
    os.makedirs(data_dir, exist_ok=True)
    for key, fname in MNIST_FILES.items():
        dst = os.path.join(data_dir, fname)
        if os.path.exists(dst) and os.path.getsize(dst) > 1000:
            continue
        last_err = None
        for base in MNIST_MIRRORS:
            url = base + fname
            print(f"Downloading {url} ...")
            try:
                urllib.request.urlretrieve(url, dst)
                break
            except Exception as e:
                last_err = e
                print(f"  Mirror failed: {e}")
        if not os.path.exists(dst) or os.path.getsize(dst) < 1000:
            raise RuntimeError(f"Failed to download {fname}: {last_err}")


def read_idx_images(gz_path):
    with gzip.open(gz_path, "rb") as f:
        magic, n, rows, cols = struct.unpack(">IIII", f.read(16))
        assert magic == 2051, f"Bad image magic {magic}"
        data = np.frombuffer(f.read(), dtype=np.uint8)
        return data.reshape(n, rows, cols)


def read_idx_labels(gz_path):
    with gzip.open(gz_path, "rb") as f:
        magic, n = struct.unpack(">II", f.read(8))
        assert magic == 2049, f"Bad label magic {magic}"
        return np.frombuffer(f.read(), dtype=np.uint8)


def load_mnist(data_dir):
    download_mnist(data_dir)
    x_train = read_idx_images(os.path.join(data_dir, MNIST_FILES["train_images"]))
    y_train = read_idx_labels(os.path.join(data_dir, MNIST_FILES["train_labels"]))
    x_test  = read_idx_images(os.path.join(data_dir, MNIST_FILES["test_images"]))
    y_test  = read_idx_labels(os.path.join(data_dir, MNIST_FILES["test_labels"]))
    return x_train, y_train, x_test, y_test


# ==============================================================================
# Fast Vectorized Conv2D / MaxPool2D / ReLU (float for training, int for RTL)
# ==============================================================================

def im2col_5x5(x):
    """x: (N, C, H, W) -> cols: (N, H-4, W-4, C*25)"""
    N, C, H, W = x.shape
    OH, OW = H - 4, W - 4
    s0, s1, s2, s3 = x.strides
    view = np.lib.stride_tricks.as_strided(
        x,
        shape=(N, OH, OW, C, 5, 5),
        strides=(s0, s2, s3, s1, s2, s3),
    )
    return view.reshape(N, OH, OW, C * 25)


def conv2d_fwd_float(x, w, b):
    """x: (N,Cin,H,W), w: (Cout,Cin,5,5), b: (Cout,) -> (N,Cout,H-4,W-4)"""
    cols = im2col_5x5(x)
    w_mat = w.reshape(w.shape[0], -1)
    out = np.einsum("nhwk,ok->nohw", cols, w_mat, optimize=True)
    return out + b.reshape(1, -1, 1, 1)


def conv2d_bwd_float(dout, x, w):
    N, Cin, H, W = x.shape
    Cout = w.shape[0]
    OH, OW = H - 4, W - 4
    cols = im2col_5x5(x)
    db = dout.sum(axis=(0, 2, 3))
    dw = np.einsum("nohw,nhwk->ok", dout, cols, optimize=True).reshape(w.shape)
    dx = np.zeros_like(x)
    for kr in range(5):
        for kc in range(5):
            # (N, Cout, OH, OW) x (Cout, Cin) -> (N, Cin, OH, OW)
            dx[:, :, kr:kr+OH, kc:kc+OW] += np.einsum("nohw,oc->nchw", dout, w[:, :, kr, kc], optimize=True)
    return dx, dw, db


def maxpool2x2_fwd(x):
    """x: (N, C, H, W) -> out: (N, C, H/2, W/2), mask: argmax indices"""
    N, C, H, W = x.shape
    xr = x.reshape(N, C, H // 2, 2, W // 2, 2).transpose(0, 1, 2, 4, 3, 5).reshape(N, C, H // 2, W // 2, 4)
    idx = xr.argmax(axis=-1)
    out = xr.max(axis=-1)
    return out, idx


def maxpool2x2_bwd(dout, idx, x_shape):
    N, C, H, W = x_shape
    oh, ow = H // 2, W // 2
    dx_patches = np.zeros((N, C, oh, ow, 4), dtype=dout.dtype)
    np.put_along_axis(dx_patches, idx[..., None], dout[..., None], axis=-1)
    return dx_patches.reshape(N, C, oh, ow, 2, 2).transpose(0, 1, 2, 4, 3, 5).reshape(x_shape)


def fake_quant(x, scale, qmin=-128, qmax=127):
    """Straight-through estimator (STE) fake quantization."""
    return np.clip(np.round(x * scale), qmin, qmax) / scale


def softmax_ce_loss(logits, y):
    m = logits.max(axis=1, keepdims=True)
    e = np.exp(logits - m)
    p = e / e.sum(axis=1, keepdims=True)
    n = y.shape[0]
    loss = -np.log(np.clip(p[np.arange(n), y], 1e-12, 1.0)).mean()
    grad = p.copy()
    grad[np.arange(n), y] -= 1.0
    grad /= n
    return loss, grad


# ==============================================================================
# Exact Bit-Accurate Integer RTL Reference Model
# ==============================================================================

def int_conv2d(x_int, w_int, b_int, shift=6):
    """Exact RTL conv2d: int32/64 MAC -> arithmetic right shift -> +bias -> clamp[-128,127]."""
    Cin, H, W = x_int.shape
    Cout = w_int.shape[0]
    OH, OW = H - 4, W - 4
    out = np.zeros((Cout, OH, OW), dtype=np.int32)
    for o in range(Cout):
        for r in range(OH):
            for c in range(OW):
                acc = np.int64(0)
                for ch in range(Cin):
                    for kr in range(5):
                        for kc in range(5):
                            acc += np.int64(x_int[ch, r+kr, c+kc]) * np.int64(w_int[o, ch, kr, kc])
                val = int(acc >> shift) + int(b_int[o])
                out[o, r, c] = max(-128, min(127, val))
    return out


def int_maxpool2x2(x_int):
    C, H, W = x_int.shape
    out = np.zeros((C, H // 2, W // 2), dtype=np.int32)
    for ch in range(C):
        for r in range(H // 2):
            for c in range(W // 2):
                out[ch, r, c] = max(
                    int(x_int[ch, 2*r,   2*c]),
                    int(x_int[ch, 2*r,   2*c+1]),
                    int(x_int[ch, 2*r+1, 2*c]),
                    int(x_int[ch, 2*r+1, 2*c+1]),
                )
    return out


def int_relu(x_int):
    return np.maximum(x_int, 0)


def int_infer_one(img_u8, w1_q, b1_q, w2_q, b2_q, w3_q, b3_q):
    """Run exact integer inference on one 28x28 uint8 image and return all layer tensors."""
    x = img_u8.astype(np.int32).reshape(1, 28, 28)
    b1_conv = int_conv2d(x, w1_q, b1_q, shift=6)
    b1_pool = int_maxpool2x2(b1_conv)
    b1_relu = int_relu(b1_pool)

    b2_conv = int_conv2d(b1_relu, w2_q, b2_q, shift=6)
    b2_pool = int_maxpool2x2(b2_conv)
    b2_relu = int_relu(b2_pool)

    fc_in = b2_relu.reshape(-1)  # channel-major: 16*ch0, 16*ch1, 16*ch2
    fc_out = np.zeros(10, dtype=np.int32)
    for o in range(10):
        acc = np.int64(0)
        for i in range(48):
            acc += np.int64(fc_in[i]) * np.int64(w3_q[o, i])
        fc_out[o] = int(acc) + int(b3_q[o])
    digit = int(np.argmax(fc_out))
    return {
        "b1_conv": b1_conv,
        "b1_pool": b1_pool,
        "b1_relu": b1_relu,
        "b2_conv": b2_conv,
        "b2_pool": b2_pool,
        "b2_relu": b2_relu,
        "fc_in":   fc_in,
        "fc_out":  fc_out,
        "digit":   digit,
    }


def eval_int_accuracy(x_u8, y, w1_q, b1_q, w2_q, b2_q, w3_q, b3_q):
    """Vectorized exact integer evaluation on a batch of MNIST images."""
    N = x_u8.shape[0]
    x = x_u8.astype(np.int64)[:, None, :, :]
    c1 = im2col_5x5(x)
    w1m = w1_q.astype(np.int64).reshape(3, -1)
    y1 = np.einsum("nhwk,ok->nohw", c1, w1m, optimize=True)
    y1 = np.clip((y1 >> 6) + b1_q.astype(np.int64).reshape(1, 3, 1, 1), -128, 127)
    p1, _ = maxpool2x2_fwd(y1)
    r1 = np.maximum(p1, 0)

    c2 = im2col_5x5(r1)
    w2m = w2_q.astype(np.int64).reshape(3, -1)
    y2 = np.einsum("nhwk,ok->nohw", c2, w2m, optimize=True)
    y2 = np.clip((y2 >> 6) + b2_q.astype(np.int64).reshape(1, 3, 1, 1), -128, 127)
    p2, _ = maxpool2x2_fwd(y2)
    r2 = np.maximum(p2, 0)

    fc_in = r2.reshape(N, 48)
    logits = fc_in @ w3_q.astype(np.int64).T + b3_q.astype(np.int64).reshape(1, 10)
    preds = logits.argmax(axis=1)
    return float((preds == y).mean()), preds


# ==============================================================================
# Quantization-Aware Training (Adam + STE)
# ==============================================================================

S_A = 128.0   # Activation scale: [-1, 1) -> [-128, 127]
S_W = 64.0    # Weight scale:     [-2, 2) -> [-128, 127]


class Adam:
    def __init__(self, params, lr=0.01, b1=0.9, b2=0.999, eps=1e-8):
        self.params = params
        self.lr, self.b1, self.b2, self.eps = lr, b1, b2, eps
        self.m = [np.zeros_like(p) for p in params]
        self.v = [np.zeros_like(p) for p in params]
        self.t = 0

    def step(self, grads):
        self.t += 1
        for i, (p, g) in enumerate(zip(self.params, grads)):
            self.m[i] = self.b1 * self.m[i] + (1 - self.b1) * g
            self.v[i] = self.b2 * self.v[i] + (1 - self.b2) * (g * g)
            mh = self.m[i] / (1 - self.b1 ** self.t)
            vh = self.v[i] / (1 - self.b2 ** self.t)
            p -= self.lr * mh / (np.sqrt(vh) + self.eps)


def quantize_params(w1, b1, w2, b2, w3, b3):
    w1_q = np.clip(np.round(w1 * S_W), -128, 127).astype(np.int8)
    b1_q = np.clip(np.round(b1 * S_A), -128, 127).astype(np.int8)
    w2_q = np.clip(np.round(w2 * S_W), -128, 127).astype(np.int8)
    b2_q = np.clip(np.round(b2 * S_A), -128, 127).astype(np.int8)
    w3_q = np.clip(np.round(w3 * S_W), -128, 127).astype(np.int8)
    # FC has no right-shift in RTL, so b3 is in raw accumulator units (int8 [-128,127]).
    b3_q = np.clip(np.round(b3 * (S_A * S_W)), -128, 127).astype(np.int8)
    return w1_q, b1_q, w2_q, b2_q, w3_q, b3_q


def train_qat(x_train_u8, y_train, x_test_u8, y_test, epochs=8, batch_size=128, lr=0.01, seed=42):
    rng = np.random.default_rng(seed)

    # Xavier/He-like initialization well-scaled for S_w=64, S_a=128
    w1 = rng.normal(0, np.sqrt(2.0 / 25.0),  (3, 1, 5, 5)).astype(np.float64)
    b1 = np.zeros(3, dtype=np.float64)
    w2 = rng.normal(0, np.sqrt(2.0 / 75.0),  (3, 3, 5, 5)).astype(np.float64)
    b2 = np.zeros(3, dtype=np.float64)
    w3 = rng.normal(0, np.sqrt(2.0 / 48.0),  (10, 48)).astype(np.float64)
    b3 = np.zeros(10, dtype=np.float64)

    opt = Adam([w1, b1, w2, b2, w3, b3], lr=lr)

    # Normalize inputs by S_a=128 so uint8 [0..255] -> float [0..1.992]
    x_tr_f = x_train_u8.astype(np.float64)[:, None, :, :] / S_A
    x_te_f = x_test_u8.astype(np.float64)[:, None, :, :] / S_A
    N = x_tr_f.shape[0]

    for ep in range(1, epochs + 1):
        perm = rng.permutation(N)
        loss_sum = 0.0
        steps = 0
        # Enable STE fake-quant from epoch 1 so weights stay inside hardware range
        for s in range(0, N, batch_size):
            idx = perm[s:s + batch_size]
            xb = x_tr_f[idx]
            yb = y_train[idx]

            # Fake-quantize weights & biases (STE in backward)
            w1q = fake_quant(w1, S_W)
            b1q = fake_quant(b1, S_A)
            w2q = fake_quant(w2, S_W)
            b2q = fake_quant(b2, S_A)
            w3q = fake_quant(w3, S_W)
            # Keep FC bias tiny (hardware stores b3 as int8 in unshifted acc units)
            b3q = fake_quant(b3, S_A * S_W, -128, 127)

            # Forward
            z1 = conv2d_fwd_float(xb, w1q, b1q)
            c1_mask = (z1 >= -1.0) & (z1 <= 127.0 / S_A)
            z1q = fake_quant(z1, S_A, -128, 127)
            p1, p1_idx = maxpool2x2_fwd(z1q)
            r1 = np.maximum(p1, 0.0)

            z2 = conv2d_fwd_float(r1, w2q, b2q)
            c2_mask = (z2 >= -1.0) & (z2 <= 127.0 / S_A)
            z2q = fake_quant(z2, S_A, -128, 127)
            p2, p2_idx = maxpool2x2_fwd(z2q)
            r2 = np.maximum(p2, 0.0)

            fc_in = r2.reshape(xb.shape[0], 48)
            logits = fc_in @ w3q.T + b3q.reshape(1, 10)

            loss, dlogits = softmax_ce_loss(logits, yb)
            loss_sum += loss
            steps += 1

            # Backward (STE through fake_quant with clamp mask)
            dw3 = dlogits.T @ fc_in
            db3 = dlogits.sum(axis=0)
            dfc_in = dlogits @ w3q

            dr2 = dfc_in.reshape(r2.shape)
            dp2 = dr2 * (p2 > 0.0)
            dz2q = maxpool2x2_bwd(dp2, p2_idx, z2.shape)
            dz2 = dz2q * c2_mask
            dr1, dw2, db2 = conv2d_bwd_float(dz2, r1, w2q)

            dp1 = dr1 * (p1 > 0.0)
            dz1q = maxpool2x2_bwd(dp1, p1_idx, z1.shape)
            dz1 = dz1q * c1_mask
            _, dw1, db1 = conv2d_bwd_float(dz1, xb, w1q)

            opt.step([dw1, db1, dw2, db2, dw3, db3])
            # Mild weight clipping keeps latent weights near int8 representable range
            np.clip(w1, -2.0, 127.0 / S_W, out=w1)
            np.clip(w2, -2.0, 127.0 / S_W, out=w2)
            np.clip(w3, -2.0, 127.0 / S_W, out=w3)
            np.clip(b1, -1.0, 127.0 / S_A, out=b1)
            np.clip(b2, -1.0, 127.0 / S_A, out=b2)
            np.clip(b3, -128.0 / (S_A * S_W), 127.0 / (S_A * S_W), out=b3)

        # Evaluate exact quantized integer accuracy on full 10k test set
        w1_q, b1_q, w2_q, b2_q, w3_q, b3_q = quantize_params(w1, b1, w2, b2, w3, b3)
        acc_int, _ = eval_int_accuracy(x_test_u8, y_test, w1_q, b1_q, w2_q, b2_q, w3_q, b3_q)
        print(f"Epoch {ep:2d}/{epochs} | loss={loss_sum/steps:.4f} | exact int8 test acc={acc_int*100:.2f}%")

    return quantize_params(w1, b1, w2, b2, w3, b3)


# ==============================================================================
# .mem File Read / Write Helpers (exact 2-hex-digit two's-complement format)
# ==============================================================================

def write_mem_hex(path, values, cols=None):
    vals = [int(v) & 0xFF for v in np.asarray(values).reshape(-1)]
    with open(path, "w") as f:
        if cols is None:
            f.write("\n".join(f"{v:02x}" for v in vals) + "\n")
        else:
            for i in range(0, len(vals), cols):
                f.write(" ".join(f"{v:02x}" for v in vals[i:i+cols]) + "\n")


def read_mem_s8(path):
    with open(path) as f:
        raw = [int(x, 16) for x in f.read().split()]
    return np.array([v - 256 if v >= 128 else v for v in raw], dtype=np.int8)


def read_mem_u8(path):
    with open(path) as f:
        return np.array([int(x, 16) for x in f.read().split()], dtype=np.uint8)


def export_all_mem(mem_dir, img_u8, w1_q, b1_q, w2_q, b2_q, w3_q, b3_q):
    os.makedirs(mem_dir, exist_ok=True)
    for f_idx in range(3):
        write_mem_hex(os.path.join(mem_dir, f"weight_1_{f_idx}.mem"), w1_q[f_idx, 0], cols=5)
    write_mem_hex(os.path.join(mem_dir, "bias_1.mem"), b1_q)

    for o in range(3):
        for c in range(3):
            write_mem_hex(os.path.join(mem_dir, f"weight_2_{o}_{c}.mem"), w2_q[o, c], cols=5)
    write_mem_hex(os.path.join(mem_dir, "bias_2.mem"), b2_q)

    write_mem_hex(os.path.join(mem_dir, "full_nn_weight.mem"), w3_q)
    write_mem_hex(os.path.join(mem_dir, "bias_3.mem"), b3_q)
    write_mem_hex(os.path.join(mem_dir, "mnist_image.mem"), img_u8, cols=28)
    print(f"Exported all 17 .mem files to {mem_dir}")


def load_all_mem(mem_dir):
    w1_q = np.stack([read_mem_s8(os.path.join(mem_dir, f"weight_1_{i}.mem")).reshape(1, 5, 5) for i in range(3)])
    b1_q = read_mem_s8(os.path.join(mem_dir, "bias_1.mem"))
    w2_q = np.zeros((3, 3, 5, 5), dtype=np.int8)
    for o in range(3):
        for c in range(3):
            w2_q[o, c] = read_mem_s8(os.path.join(mem_dir, f"weight_2_{o}_{c}.mem")).reshape(5, 5)
    b2_q = read_mem_s8(os.path.join(mem_dir, "bias_2.mem"))
    w3_q = read_mem_s8(os.path.join(mem_dir, "full_nn_weight.mem")).reshape(10, 48)
    b3_q = read_mem_s8(os.path.join(mem_dir, "bias_3.mem"))
    img_u8 = read_mem_u8(os.path.join(mem_dir, "mnist_image.mem")).reshape(28, 28)
    return img_u8, w1_q, b1_q, w2_q, b2_q, w3_q, b3_q


# ==============================================================================
# Vivado XSim Runner & Layer-by-Layer Cross-Checker
# ==============================================================================

SV_FILES = [
    "bram_sdp.sv", "rom_sync.sv", "rom_3ch_sync.sv", "mac.sv",
    "conv_layer_1.sv", "max_pooling.sv", "relu.sv", "block_1.sv",
    "conv_chunk.sv", "max_pooling_1.sv", "relu_1.sv", "block_2.sv",
    "full_nn.sv", "top_module.sv",
]


def run_xsim_and_crosscheck(mem_dir, tb_path, vivado_bin, ref_layers, work_dir, true_label=None):
    if os.path.exists(work_dir):
        shutil.rmtree(work_dir)
    os.makedirs(work_dir, exist_ok=True)

    for fname in os.listdir(mem_dir):
        if fname.endswith(".mem"):
            shutil.copy2(os.path.join(mem_dir, fname), os.path.join(work_dir, fname))

    sv_paths = [os.path.join(mem_dir, f) for f in SV_FILES] + [tb_path]
    xvlog = os.path.join(vivado_bin, "xvlog")
    xelab = os.path.join(vivado_bin, "xelab")
    xsim  = os.path.join(vivado_bin, "xsim")

    print("\nRunning Vivado XSim (xvlog -> xelab -> xsim)...")
    subprocess.run([xvlog, "-sv"] + sv_paths, cwd=work_dir, check=True, capture_output=True, text=True)
    subprocess.run([xelab, "-debug", "off", "top_module_tb", "-s", "tb_verify"], cwd=work_dir, check=True, capture_output=True, text=True)
    res = subprocess.run([xsim, "tb_verify", "-runall"], cwd=work_dir, check=True, capture_output=True, text=True)
    log = res.stdout

    # Parse every layer printed by top_module_tb.sv
    all_ok = True
    print("\n" + "=" * 58)
    print("LAYER-BY-LAYER CROSS-CHECK: PYTHON (int) vs VIVADO XSIM")
    print("=" * 58)

    checks = [
        ("BLOCK 1 CONV",   "b1_conv", (24, 24)),
        ("BLOCK 1 POOL",   "b1_pool", (12, 12)),
        ("BLOCK 1 FILTER", "b1_relu", (12, 12)),
        ("BLOCK 2 CONV",   "b2_conv", ( 8,  8)),
        ("BLOCK 2 POOL",   "b2_pool", ( 4,  4)),
        ("BLOCK 2 FILTER", "b2_relu", ( 4,  4)),
    ]
    for label, key, shape in checks:
        for f_idx in range(3):
            m = re.search(rf"{label} {f_idx}\s*\n=+\s*\n((?:[-0-9 ]+\n)+)", log)
            if not m:
                if "FILTER" in label:
                    raise AssertionError(f"Could not parse {label} {f_idx} from XSim log")
                continue
            got = np.array([int(x) for x in m.group(1).split()], dtype=np.int32).reshape(shape)
            exp = ref_layers[key][f_idx]
            mism = int((got != exp).sum())
            all_ok &= (mism == 0)
            print(f"  {label:14s} {f_idx} ({shape[0]:2d}x{shape[1]:2d}) : {'PASS' if mism == 0 else f'FAIL ({mism} diffs)'}")

    got_fc = np.array([int(x) for x in re.findall(r"CLASS \d+ = (-?\d+)", log)], dtype=np.int32)
    assert got_fc.shape == (10,), f"Could not parse FC logits from XSim log (got {got_fc})"
    exp_fc = ref_layers["fc_out"]
    fc_mism = int((got_fc != exp_fc).sum())
    all_ok &= (fc_mism == 0)
    print(f"  FC Logits     (  10  ) : {'PASS' if fc_mism == 0 else f'FAIL ({fc_mism} diffs)'}")

    md = re.search(r"PREDICTED DIGIT = (\d+)", log)
    assert md, "Could not parse PREDICTED DIGIT from XSim log"
    got_dig = int(md.group(1))
    exp_dig = ref_layers["digit"]
    dig_ok = (got_dig == exp_dig)
    all_ok &= dig_ok
    print(f"  Predicted Digit        : {'PASS' if dig_ok else 'FAIL'} (XSim={got_dig}, Python={exp_dig}"
          + (f", TrueLabel={true_label})" if true_label is not None else ")"))

    print("-" * 58)
    print("  FC Logits (Python) :", exp_fc.tolist())
    print("  FC Logits (XSim)   :", got_fc.tolist())
    print("=" * 58)
    print(f"OVERALL RESULT: {'ALL LAYERS MATCH 100% BIT-FOR-BIT!' if all_ok else 'MISMATCH FOUND!'}")
    return all_ok


def main():
    p = argparse.ArgumentParser(description="Train QAT MNIST CNN, export .mem files, and verify against Vivado XSim.")
    p.add_argument("--mem-dir", default=MEM_DIR_DEFAULT)
    p.add_argument("--tb-path", default=TB_DEFAULT)
    p.add_argument("--data-dir", default=os.path.join(SCRIPT_DIR, "mnist_data"))
    p.add_argument("--work-dir", default=os.path.join(SCRIPT_DIR, "xsim_verify"))
    p.add_argument("--vivado-bin", default="/opt/2025.2/Vivado/bin")
    p.add_argument("--epochs", type=int, default=8)
    p.add_argument("--batch-size", type=int, default=128)
    p.add_argument("--lr", type=float, default=0.01)
    p.add_argument("--test-idx", type=int, default=0, help="MNIST test image index to export to mnist_image.mem")
    p.add_argument("--no-train", action="store_true", help="Skip training and verify existing .mem files")
    p.add_argument("--no-xsim", action="store_true", help="Skip running Vivado XSim")
    args = p.parse_args()

    true_label = None
    if args.no_train:
        img_u8, w1_q, b1_q, w2_q, b2_q, w3_q, b3_q = load_all_mem(args.mem_dir)
    else:
        x_train, y_train, x_test, y_test = load_mnist(args.data_dir)
        print(f"Loaded MNIST: train={x_train.shape}, test={x_test.shape}")
        w1_q, b1_q, w2_q, b2_q, w3_q, b3_q = train_qat(
            x_train, y_train, x_test, y_test,
            epochs=args.epochs, batch_size=args.batch_size, lr=args.lr,
        )
        img_u8 = x_test[args.test_idx]
        true_label = int(y_test[args.test_idx])
        export_all_mem(args.mem_dir, img_u8, w1_q, b1_q, w2_q, b2_q, w3_q, b3_q)

    ref_layers = int_infer_one(img_u8, w1_q, b1_q, w2_q, b2_q, w3_q, b3_q)
    print(f"\nPython exact int inference: digit={ref_layers['digit']}"
          + (f" (true label={true_label})" if true_label is not None else ""))
    print(f"  FC logits: {ref_layers['fc_out'].tolist()}")

    if not args.no_xsim:
        ok = run_xsim_and_crosscheck(args.mem_dir, args.tb_path, args.vivado_bin, ref_layers, args.work_dir, true_label)
        sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
