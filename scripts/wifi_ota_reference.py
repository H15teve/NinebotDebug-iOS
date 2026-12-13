#!/usr/bin/env python3
"""TFT Wi-Fi 刷写（仪表热点上的 TCP 192.168.1.1:16868）的独立参考实现，只用标准库。

它不参与 App 运行，只用来生成 Tests/NinebotDebugTests/Fixtures/wifi_ota_golden.json：
App 里的客户端（Sources/WiFi/TftWiFiOTAClient.swift）在同样的输入下必须逐帧复现这里的输出。

三部分来源：
  帧格式 / 校验和 / CRC / 客户端状态机
      逐行对照安卓版 NinebotDebug 的 TftWifiOtaClient.java（2.8.5）。
  仪表模型 Dash
      按原厂 AP 固件（nuttx_ap.bin，MMAX2 110P v2.5.15 build 607）静态阅读的结果写。
      读出来的地址：
        com_protocol_process  0x0c121ef4  收包：5A A5 + len(<=0x80)，整帧 len+9，校验和覆盖 [2, 7+len)
        proto_checksum_calc   0x0c121ce0  ~sum & 0xFFFF
        com_protocol_response 0x0c121d5c  应答 5A A5 len 23 <src> 0B status payload csum(2)
        ota_begin_process     0x0c1228ec  车速 > 0.9 km/h → status 9；包 > 7 MiB → status 1；
                                            应答 {3, window u16, resume i32}；同一 MD5 才断点续传
        ota_trans_process     0x0c122500  序号字段 == (expected+1) % window；窗口末包或最后一包才应答
                                            status 0 + 已收序号；乱序应答 status 5 + 期望序号；
                                            第 0 包只做包头检查、不写文件（日志 "need write:0"）
        ota_verify_process    0x0c122320  MD5 一致 → status 0；否则 status 8、删文件、不安装
        monitor_reset_thread  0x0c1220a8  校验通过后 8 秒自行重启
        mcu_reset_process     0x0c12206c  收到复位命令立即重启
      没有实车验证过的：仪表真实的 window 值和时序。
  测试固件
      Python 和 Swift 两边各自按同一公式生成伪随机字节，不用把几 MB 的数据放进仓库。

用法（在仓库根目录）：
  python3 scripts/wifi_ota_reference.py            # 写 fixtures 并打印摘要
  python3 scripts/wifi_ota_reference.py --check    # 只校验现有 fixtures 能逐字节重新生成
"""
import hashlib
import json
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURE = ROOT / "Tests" / "NinebotDebugTests" / "Fixtures" / "wifi_ota_golden.json"

SRC_APP = 0x3E
DST_TFT = 0x23
CMD_IAP_BEGIN = 7
CMD_IAP_WRITE = 8
CMD_IAP_CRC = 9
CMD_IAP_RESET = 10
CMD_RESPONSE = 0x0B
PACKET_SIZE = 128
DEFAULT_WINDOW = 128
MAX_FIRMWARE = 0x700000
D2X5 = b"D2X5"
ZIP_LOCAL = b"PK\x03\x04"


# ---- 帧 -----------------------------------------------------------------------------

def checksum(frame, start, end):
    """TftWifiOtaClient.writeFrame / readResponse 里的 sum 与 csum（逐字照搬）。"""
    total = 0
    for i in range(start, end):
        total += frame[i] & 0xFF
    return (~total) & 0xFFFF


def request_frame(cmd, index, payload):
    length = len(payload)
    frame = bytearray(9 + length)
    frame[0] = 0x5A
    frame[1] = 0xA5
    frame[2] = length & 0xFF
    frame[3] = SRC_APP & 0xFF
    frame[4] = DST_TFT & 0xFF
    frame[5] = cmd & 0xFF
    frame[6] = index & 0xFF
    frame[7:7 + length] = payload
    csum = checksum(frame, 2, 7 + length)
    frame[7 + length] = csum & 0xFF
    frame[8 + length] = (csum >> 8) & 0xFF
    return bytes(frame)


def response_frame(status, payload=b""):
    """com_protocol_response 在 TCP 上下文（ctx[1] == 0）里的输出。"""
    length = len(payload)
    frame = bytearray(9 + length)
    frame[0] = 0x5A
    frame[1] = 0xA5
    frame[2] = length & 0xFF
    frame[3] = DST_TFT
    frame[4] = SRC_APP
    frame[5] = CMD_RESPONSE
    frame[6] = status & 0xFF
    frame[7:7 + length] = payload
    csum = checksum(frame, 2, 7 + length)
    frame[7 + length] = csum & 0xFF
    frame[8 + length] = (csum >> 8) & 0xFF
    return bytes(frame)


def parse_request(frame):
    """com_protocol_process 的收包检查。返回 (cmd, index, payload) 或 None（校验失败）。"""
    if len(frame) < 9 or frame[0] != 0x5A or frame[1] != 0xA5:
        return None
    length = frame[2]
    if length > 0x80 or len(frame) != length + 9:
        return None
    if checksum(frame, 2, 7 + length) != (frame[7 + length] | (frame[8 + length] << 8)):
        return None
    return frame[5], frame[6], bytes(frame[7:7 + length])


def iap_crc(firmware):
    """TftWifiOtaClient.calculateIapCrc。"""
    total = 0
    for value in firmware:
        total += value & 0xFF
    return (~total) & 0xFFFFFFFF


def lcg_bytes(count, seed):
    """测试固件：两边的语言各自按同一公式生成，不用把几 MB 的数据放进仓库。"""
    x = seed & 0xFFFFFFFF
    out = bytearray(count)
    for i in range(count):
        x = (x * 1103515245 + 12345) & 0xFFFFFFFF
        out[i] = (x >> 16) & 0xFF
    return bytes(out)


def sample_firmware(count, seed=1, header=True):
    data = bytearray(lcg_bytes(count, seed))
    if header and count >= 16:
        data[0:16] = bytes.fromhex("44325835112233445566778800000001")
    return bytes(data)


# ---- 仪表模型 -------------------------------------------------------------------------

class Dash:
    """原厂 AP 的 OTA 服务（见文件头的地址）。一次实例 = 一台没断电的仪表：
    saved（data/fota_item + data/ota.zip）跨连接保留，断线后同一个 MD5 可以续传。"""

    def __init__(self, window=DEFAULT_WINDOW, stationary=True, drop=(), close_after=None):
        self.window = window
        self.stationary = stationary
        self.drop = set(drop)          # 假装这些包在仪表侧丢了（kfifo 溢出那一类）
        self.close_after = close_after  # 收到这么多包后仪表断开连接（重启 / 掉线）
        self.saved = {}                # md5 -> (expected, file)
        self.begin_count = 0
        self.closed = False
        self.log = []
        self.verified = False
        self.installed = False
        self._reset_session()

    def _reset_session(self, enter=0):
        self.enter = enter
        self.expected = -1
        self.size = 0
        self.md5 = None
        self.stream = b""     # 收到的全部包（含第 0 包），MD5 的输入
        self.file = b""       # 写进 data/ota.zip 的部分（不含第 0 包）

    def _last_index(self):
        return (self.size + PACKET_SIZE - 1) // PACKET_SIZE - 1

    def _reply(self, status, payload=b""):
        self.log.append("reply status=%d payload=%s" % (status, payload.hex()))
        return response_frame(status, payload)

    def _acked(self, status):
        return self._reply(status, struct.pack("<i", self.expected))

    def _save(self):
        if self.md5 is not None and self.expected >= 0:
            self.saved[self.md5] = (self.expected, self.file)

    def on_frame(self, frame):
        """一整帧请求 → 要发回客户端的应答帧列表。之后 closed 为 True 表示仪表断了连接。"""
        if self.closed:
            raise RuntimeError("connection is closed")
        parsed = parse_request(frame)
        if parsed is None:
            return [self._reply(8)]
        cmd, index, payload = parsed
        if cmd == CMD_IAP_BEGIN:
            return self._begin(payload)
        if cmd == CMD_IAP_WRITE:
            return self._write(index, payload)
        if cmd == CMD_IAP_CRC:
            return self._verify(payload)
        if cmd == CMD_IAP_RESET:
            self.log.append("reset: reboot (installed=%s)" % self.installed)
            self.closed = True
            return []
        return self._reply(8)

    def _begin(self, payload):
        self.begin_count += 1
        self._reset_session()
        if not self.stationary:
            return [self._reply(9, struct.pack("<BHi", 3, self.window, -1))]
        size = struct.unpack_from("<I", payload, 0)[0]
        if size > MAX_FIRMWARE:
            return [self._reply(1, struct.pack("<BHi", 3, self.window, -1))]
        self.size = size
        self.md5 = payload[4:20] if len(payload) == 20 else None
        resume = -1
        if self.md5 is not None and self.md5 in self.saved:
            expected, file = self.saved[self.md5]
            # 文件大小必须等于 recved_packets << 7，否则仪表当作没有断点；
            # MD5 上下文从 data/fota_item 恢复 = 上次会话收到的 (expected+1) 个包
            prefix = getattr(self, "stream_prefix", b"")[: (expected + 1) * PACKET_SIZE]
            if expected >= 0 and len(file) == expected << 7 \
                    and len(prefix) == (expected + 1) * PACKET_SIZE:
                resume = expected
                self.expected = expected
                self.file = file
                self.stream = prefix
        self.enter = 2
        self.log.append("begin size=%d resume=%d window=%d" % (size, resume, self.window))
        return [self._reply(0, struct.pack("<BHi", 3, self.window, resume))]

    def prime_stream(self, firmware):
        """断点续传时仪表里已有的 MD5 上下文 = 上一次会话收到的包。测试在第二次 BEGIN 之前调用。"""
        self.stream_prefix = firmware

    def _write(self, index, payload):
        if self.enter != 2:
            self.enter = 0
            self.closed = True
            return [self._acked(4)]
        expected_next = self.expected + 1
        if expected_next % self.window != index:
            # ota_trans_process：窗口最后一包重发、或全部收齐 → 再应答一次 0；其它乱序 → 5
            if self.expected % self.window == self.window - 1 and index == (self.expected & 0xFF):
                return [self._acked(0)]
            if self.expected == self._last_index():
                return [self._acked(0)]
            return [self._acked(5)]
        if len(payload) <= 23:
            self.log.append("assert: payload too short")
            self.closed = True
            return []
        absolute = expected_next
        if absolute in self.drop:
            self.log.append("drop packet %d" % absolute)
            return []
        if self.expected == -1:
            if payload[:4] != D2X5 and payload[:4] != ZIP_LOCAL:
                self.log.append("invalid fw header: reboot, nothing installed")
                self.enter = 0
                self._reset_session()
                self.closed = True
                return [self._acked(7)]
            # 第 0 包：进 MD5，不写文件
        else:
            self.file += payload
        self.stream += payload
        self.expected = absolute
        if not self.stationary:
            self.log.append("speed too fast: abort")
            self._save()
            self._reset_session()
            self.closed = True
            return [self._acked(4)]
        replies = []
        if index == self.window - 1 or self.expected == self._last_index():
            self._save()
            replies.append(self._acked(0))
        if self.close_after is not None and self.expected >= self.close_after:
            self.log.append("connection dropped after packet %d" % self.expected)
            self._save()
            self._reset_session()
            self.closed = True
        return replies

    def _verify(self, payload):
        if self.enter == 0:
            self._reset_session()
            self.closed = True
            return [self._reply(4)]
        self.enter = 3
        calc = hashlib.md5(self.stream).digest()
        if self.md5 is not None and calc == self.md5 and len(self.stream) == self.size:
            self.verified = True
            self.saved.pop(self.md5, None)   # /data/fota_item 被删
            self.log.append("md5 ok: dash reboots by itself within 8 s")
            return [self._reply(0)]
        self.log.append("md5 mismatch: delete ota.zip, reboot without installing")
        self._reset_session()
        self.closed = True
        return [self._reply(8)]

    def install_if_reset(self):
        """仪表重启：校验通过过的才安装。"""
        self.installed = self.installed or (self.verified and self.closed)


# ---- 客户端（安卓版 runWifiOta 的逐行移植，正常路径） -----------------------------------

def java_client(firmware, dash, events):
    md5 = hashlib.md5(firmware).digest()
    crc = iap_crc(firmware)

    def send(frame):
        """同步模型：帧立刻被仪表处理，应答紧跟在触发它的请求后面记下。"""
        if dash.closed:
            raise ConnectionError("dash closed the connection")
        events.append(["c", frame.hex()])
        replies = dash.on_frame(frame)
        for reply in replies:
            events.append(["d", reply.hex()])
        return replies

    begin_replies = send(request_frame(CMD_IAP_BEGIN, 0, struct.pack("<I", len(firmware)) + md5))
    if dash.closed or dash.enter != 2:
        raise RuntimeError("BEGIN refused")

    # readResponse(in) → beginData
    begin_data = bytes(begin_replies[0][7:-2])
    response_pack_count = struct.unpack_from("<H", begin_data, 1)[0] if len(begin_data) >= 3 \
        else DEFAULT_WINDOW
    if response_pack_count <= 0 or response_pack_count > 255:
        response_pack_count = DEFAULT_WINDOW
    resume_index = struct.unpack_from("<i", begin_data, 3)[0] if len(begin_data) >= 7 else -1
    packet_count = (len(firmware) + PACKET_SIZE - 1) // PACKET_SIZE
    packet_index = resume_index + 1 if resume_index >= 0 else 0

    while packet_index < packet_count:
        window_end = min(packet_count - 1, ((packet_index // response_pack_count) + 1) * response_pack_count - 1)
        for idx in range(packet_index, window_end + 1):
            offset = idx * PACKET_SIZE
            chunk = firmware[offset:offset + PACKET_SIZE]
            send(request_frame(CMD_IAP_WRITE, idx % response_pack_count, chunk))
        # readResponse(in) → writeResp（正常路径只有一个应答：status 0）
        if dash.closed:
            raise ConnectionError("dash closed the connection")
        packet_index = window_end + 1

    send(request_frame(CMD_IAP_CRC, 0, struct.pack("<I", crc)))
    if dash.closed:
        raise ConnectionError("dash closed the connection")
    send(request_frame(CMD_IAP_RESET, 0, b""))


def digest_of(events):
    hasher = hashlib.sha256()
    for direction, hex_bytes in events:
        hasher.update((direction + hex_bytes + "\n").encode())
    return hasher.hexdigest()


def run_scenario(scenario):
    dash = Dash(window=scenario.get("window", DEFAULT_WINDOW))
    firmware = sample_firmware(scenario["size"], scenario.get("seed", 1), scenario.get("header", True))
    events = []
    phases = []
    cut = scenario.get("cut_after")
    if cut is not None:
        # 第一遍：传到第 cut_after 包时仪表断线（安卓客户端在这一步会报错）；第二遍续传
        dash.close_after = cut
        try:
            java_client(firmware, dash, [])
        except (ConnectionError, RuntimeError):
            pass
        assert dash.closed and not dash.verified, "the first attempt must be cut short"
        dash.closed = False
        dash.close_after = None
        dash.prime_stream(firmware)
        breakpoint = dash.saved[hashlib.md5(firmware).digest()][0]
        assert breakpoint == cut, breakpoint   # 断线时 save_ota_context 存下的 expected
        phases.append(breakpoint)
    java_client(firmware, dash, events)
    assert dash.verified, "dash did not verify the transfer"
    dash.install_if_reset()
    assert dash.installed, "a verified transfer must install on reset"
    assert dash.file == firmware[PACKET_SIZE:], "ota.zip must be the stream without the header packet"
    return dash, events


def main(argv):
    scenarios = [
        {"name": "a_157_packets", "size": 20000},
        {"name": "b_one_window", "size": 16384},
        {"name": "c_129_packets", "size": 16512},
        {"name": "d_window8", "size": 20000, "window": 8},
        {"name": "e_resume_after_drop", "size": 20000, "cut_after": 100},
        {"name": "f_window3_uneven", "size": 1000, "window": 3},
        {"name": "g_single_packet", "size": 100},
        {"name": "h_exact_two_windows", "size": 256 * 128},
    ]
    out = {"source": "scripts/wifi_ota_reference.py", "scenarios": []}
    for scenario in scenarios:
        dash, events = run_scenario(scenario)
        entry = {
            "name": scenario["name"],
            "size": scenario["size"],
            "seed": scenario.get("seed", 1),
            "window": scenario.get("window", DEFAULT_WINDOW),
            "cut_after": scenario.get("cut_after"),
            "resume_index": dash.log and next(
                (int(line.split("resume=")[1].split()[0]) for line in dash.log
                 if line.startswith("begin") and "resume=-1" not in line), None),
            "event_count": len(events),
            "digest": digest_of(events),
            "md5": hashlib.md5(sample_firmware(scenario["size"], scenario.get("seed", 1))).hexdigest(),
            "crc": "%08x" % iap_crc(sample_firmware(scenario["size"], scenario.get("seed", 1))),
        }
        if len(events) <= 400:
            entry["events"] = events
        out["scenarios"].append(entry)
        print("%-22s size=%-7d packets=%-5d frames=%-5d begins=%d" % (
            entry["name"], entry["size"], (entry["size"] + 127) // 128, len(events), dash.begin_count))

    # 明文向量：几条固定的帧，给单元测试直接比对
    md5 = hashlib.md5(b"1234567890").digest()
    vectors = {
        "begin": request_frame(CMD_IAP_BEGIN, 0, struct.pack("<I", 4116336) + md5).hex(),
        "write_index_0": request_frame(CMD_IAP_WRITE, 0, bytes(range(128))).hex(),
        "write_index_7": request_frame(CMD_IAP_WRITE, 7, b"\xff" * 128).hex(),
        "crc": request_frame(CMD_IAP_CRC, 0, struct.pack("<I", iap_crc(b"1234567890"))).hex(),
        "reset": request_frame(CMD_IAP_RESET, 0, b"").hex(),
        "crc_1234567890": "%08x" % iap_crc(b"1234567890"),
        "crc_empty": "%08x" % iap_crc(b""),
        "begin_ok_reply": response_frame(0, struct.pack("<BHi", 3, 128, -1)).hex(),
        "begin_ok_resume_199": response_frame(0, struct.pack("<BHi", 3, 64, 199)).hex(),
        "ack_127": response_frame(0, struct.pack("<i", 127)).hex(),
        "resend_from_4": response_frame(5, struct.pack("<i", 4)).hex(),
        "verify_fail": response_frame(8).hex(),
        "speed_too_fast": response_frame(9, struct.pack("<BHi", 3, 128, -1)).hex(),
        "too_large": response_frame(1, struct.pack("<BHi", 3, 128, -1)).hex(),
    }
    out["vectors"] = vectors
    print()
    for name, value in vectors.items():
        print("%-22s %s" % (name, value))

    # 完整大小（4,116,336 字节，一个真实 TFT 固件包的大小）只留摘要
    firmware = sample_firmware(4116336, 7)
    dash = Dash()
    events = []
    java_client(firmware, dash, events)
    assert dash.verified and dash.file == firmware[128:]
    out["full_size"] = {
        "size": len(firmware),
        "seed": 7,
        "packets": (len(firmware) + 127) // 128,
        "event_count": len(events),
        "digest": digest_of(events),
        "md5": hashlib.md5(firmware).hexdigest(),
        "crc": "%08x" % iap_crc(firmware),
    }
    print()
    print("full_size size=%d packets=%d frames=%d" % (len(firmware), out["full_size"]["packets"], len(events)))

    text = json.dumps(out, indent=1, ensure_ascii=False) + "\n"
    if "--check" in argv:
        current = FIXTURE.read_text(encoding="utf-8")
        if current != text:
            print("FIXTURE DIFFERS: regenerate with %s" % Path(__file__).name)
            return 1
        print("fixture is up to date (%d bytes)" % len(text))
        return 0
    FIXTURE.parent.mkdir(parents=True, exist_ok=True)
    FIXTURE.write_text(text, encoding="utf-8", newline="\n")
    print("wrote %s (%d bytes)" % (FIXTURE, len(text)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
