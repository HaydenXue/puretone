"""用纯 Python 复刻 melune_audio.cpp 里的卷积内核，验证分块 overlap-save 的下标与幅度。

判定标准：
1) IR 为单点冲激（h[0]=1）时，输出应逐点等于输入（误差 < 1e-6）。
2) IR 为单点延迟冲激（h[d]=1）时，输出应等于输入整体延迟 d 个样本。
3) 随机 IR 时与直接线性卷积（截断到 IR 长度）一致（误差 < 1e-4）。
"""
import cmath
import math
import random

P = 1024
N = 2048
MAX_PARTS = 12


def fft(x):
    n = len(x)
    if n == 1:
        return x[:]
    even = fft(x[0::2])
    odd = fft(x[1::2])
    out = [0j] * n
    for k in range(n // 2):
        t = cmath.exp(-2j * math.pi * k / n) * odd[k]
        out[k] = even[k] + t
        out[k + n // 2] = even[k] - t
    return out


class Convolver:
    def __init__(self, ir):
        self.parts = min(MAX_PARTS, (len(ir) + P - 1) // P)
        self.H = []
        for p in range(self.parts):
            block = [0.0] * N
            for i in range(P):
                src = p * P + i
                if src < len(ir):
                    block[i] = float(ir[src])
            self.H.append(fft([complex(v, 0) for v in block]))
        self.hist = [[0j] * N for _ in range(max(1, self.parts))]
        self.pos = 0
        self.prev = [0.0] * P

    def process(self, block):
        cur = [complex(self.prev[i], 0) for i in range(P)] + [complex(block[i], 0) for i in range(P)]
        X = fft(cur)
        self.hist[self.pos] = X
        acc = [0j] * N
        for p in range(self.parts):
            slot = (self.pos + self.parts - p) % self.parts
            hp = self.H[p]
            xp = self.hist[slot]
            for k in range(N):
                acc[k] += hp[k] * xp[k]
        # 逆变换
        y = fft([c.conjugate() for c in acc])
        y = [c.conjugate() / N for c in y]
        out = [y[P + i].real for i in range(P)]
        self.prev = list(block)
        self.pos = (self.pos + 1) % self.parts
        return out


def run(ir, signal):
    conv = Convolver(ir)
    out = []
    for i in range(0, len(signal), P):
        block = signal[i:i + P]
        block = block + [0.0] * (P - len(block))
        out.extend(conv.process(block))
    return out[:len(signal)]


def direct(ir, signal):
    out = [0.0] * len(signal)
    for n in range(len(signal)):
        acc = 0.0
        for j in range(min(len(ir), n + 1)):
            acc += ir[j] * signal[n - j]
        out[n] = acc
    return out


signal = [math.sin(0.03 * n) * 0.5 for n in range(4 * P)]

# 1) 单位冲激
imp = [0.0] * 8
imp[0] = 1.0
got = run(imp, signal)
err1 = max(abs(got[i] - signal[i]) for i in range(len(signal)))
print("unit impulse max err:", round(err1, 9))

# 2) 延迟冲激
for d in (0, 1, 7, 300, 1023, 1024, 1500):
    ir = [0.0] * (d + 1)
    ir[d] = 1.0
    got = run(ir, signal)
    err = max(abs(got[i] - (signal[i - d] if i >= d else 0.0)) for i in range(len(signal)))
    print(f"delay {d} max err:", round(err, 9))

# 3) 随机 IR 与直接卷积对比
random.seed(7)
ir = [random.uniform(-1, 1) for _ in range(1500)]
ir = [v * math.exp(-i / 400.0) for i, v in enumerate(ir)]
a = run(ir, signal)
b = direct(ir, signal)
err3 = max(abs(a[i] - b[i]) for i in range(len(signal)))
print("random IR vs direct max err:", round(err3, 6))

# 4) 单块长度 IR 的能量是否合理（不应爆掉）
peak = max(abs(v) for v in a)
print("peak:", round(peak, 4), "input peak:", round(max(abs(v) for v in signal), 4))
