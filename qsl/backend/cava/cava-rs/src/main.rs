// cava-relay — 将 cava 的二进制频谱数据中继给 QML
//
// 两种模式：
//   cava-relay --stdout  直接向 stdout 吐 30 字节 CSV 行（30fps + 静音帧去重），
//                        零临时文件 / 零 rename / 无需 python3 轮询进程（推荐）
//   cava-relay           兼容旧模式：原子写入 $XDG_RUNTIME_DIR/qsl/cava.bin
//
// 生命周期：
//   由 QML/Quickshell 通过 Process 启动和终止。

use std::fmt::Write as FmtWrite;
use std::fs;
use std::io::{self, Read, Write};
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::thread;
use std::time::Duration;

const BAR_COUNT: usize = 30;
// UI 消费上限为 25–30fps；30fps 直接把 cava 四线程 FFT CPU 压低近半
const FRAMERATE: u32 = 30;

fn output_file() -> String {
    let runtime = std::env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into());
    format!("{}/qsl/cava.bin", runtime)
}

fn main() {
    let stdout_mode = std::env::args().any(|a| a == "--stdout");
    let out = output_file();
    if !stdout_mode {
        if let Some(parent) = std::path::Path::new(&out).parent() {
            fs::create_dir_all(parent).ok();
        }
    }

    let config_path = match write_cava_config() {
        Ok(p) => p,
        Err(e) => {
            eprintln!("cava-relay: 无法写入配置: {}", e);
            return;
        }
    };

    let mut child = match spawn_cava(&config_path) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("cava-relay: 无法启动 cava: {}", e);
            let _ = fs::remove_file(&config_path);
            return;
        }
    };

    let stdout = match child.stdout.take() {
        Some(s) => s,
        None => {
            eprintln!("cava-relay: cava 没有 stdout");
            let _ = child.kill();
            return;
        }
    };

    let mut reader = io::BufReader::new(stdout);
    let mut frame = [0u8; BAR_COUNT];
    let mut last_frame = [0u8; BAR_COUNT];
    let mut has_last = false;
    let mut line_buf = String::with_capacity(BAR_COUNT * 4 + 2);
    let mut out_writer = io::BufWriter::with_capacity(256, io::stdout());

    loop {
        match reader.read_exact(&mut frame) {
            Ok(()) => {
                if stdout_mode {
                    // 静音/静止帧去重：连续相同帧不重复唤醒 QML，恢复有声立刻吐帧
                    if has_last && frame == last_frame {
                        continue;
                    }
                    last_frame = frame;
                    has_last = true;

                    line_buf.clear();
                    for (i, &b) in frame.iter().enumerate() {
                        if i > 0 {
                            line_buf.push(',');
                        }
                        let _ = write!(line_buf, "{}", b);
                    }
                    line_buf.push('\n');

                    if out_writer.write_all(line_buf.as_bytes()).is_err()
                        || out_writer.flush().is_err()
                    {
                        // 下游管道关闭（Quickshell 停掉 Process），立刻收尾退出
                        break;
                    }
                } else {
                    // 兼容旧文件模式：原子写入
                    let tmp = format!("{}.tmp", out);
                    if fs::write(&tmp, &frame).is_ok() {
                        let _ = fs::rename(&tmp, &out);
                    }
                }
            }
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => {
                eprintln!("cava-relay: cava 退出，1 秒后重试...");
                let _ = child.wait();
                thread::sleep(Duration::from_secs(1));

                match spawn_cava(&config_path) {
                    Ok(c) => {
                        child = c;
                        if let Some(s) = child.stdout.take() {
                            reader = io::BufReader::new(s);
                            continue;
                        }
                    }
                    Err(e2) => eprintln!("cava-relay: 重启失败: {}", e2),
                }
                break;
            }
            Err(e) => {
                eprintln!("cava-relay: 读取错误: {}", e);
                break;
            }
        }
    }

    let _ = child.kill();
    let _ = child.wait();
    if !stdout_mode {
        let _ = fs::remove_file(&out);
    }
}

fn write_cava_config() -> io::Result<PathBuf> {
    let config = format!(
        concat!(
            "[general]\n",
            "framerate={framerate}\n",
            "bars={bars}\n",
            "autosens=1\n",
            "\n",
            "[output]\n",
            "method=raw\n",
            "raw_target=/dev/stdout\n",
            "data_format=binary\n",
            "bit_format=8bit\n",
            "channels=mono\n",
            "mono_option=average\n",
            "\n",
            "[smoothing]\n",
            "noise_reduction=35\n",
            "integral=90\n",
            "gravity=95\n",
            "ignore=2\n",
            "monstercat=1.5\n",
        ),
        framerate = FRAMERATE,
        bars = BAR_COUNT,
    );

    let path = PathBuf::from(format!(
        "{}/qsl_cava.conf",
        std::env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into())
    ));
    fs::write(&path, &config)?;
    Ok(path)
}

fn spawn_cava(config_path: &PathBuf) -> io::Result<Child> {
    Command::new("cava")
        .arg("-p")
        .arg(config_path)
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .stdin(Stdio::null())
        .spawn()
}
