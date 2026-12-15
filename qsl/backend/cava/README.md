# cava — 纯 Rust 音频频谱引擎

> PipeWire (`@DEFAULT_MONITOR@` via `libpulse-simple.so`) → 纯 Rust 2048 点 FFT → stdout CSV (30 柱)

已完全摆脱外部 `cava` 进程与 `fftw3` 依赖，单二进制零外部 crate：
- `60fps` 音频时钟阻塞采样（`44.1kHz mono f32`，每帧 `735` 样本）
- 原生基-2 Cooley-Tukey 2048 点 FFT（栈上全定长数组，零逐帧堆分配）
- 30 段对数频带（`50Hz–8kHz`）+ `1/f` 均衡 + Autosens + Monstercat 平滑 + 重力回落
- 静音快速跳过 FFT + 静止帧去重，安静段 0 字节输出

## 用法

```bash
cava-relay --stdout   # 推荐：stdout 逐行输出 30 个 0-255 逗号分隔值（Cava.qml 直读）
cava-relay            # 兼容旧模式：原子写入 $XDG_RUNTIME_DIR/qsl/cava.bin
```

## 构建

```bash
cd cava-rs && cargo build --release && install -m 755 target/release/cava-relay ../build/cava-relay
```
