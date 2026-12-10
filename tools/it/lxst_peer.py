#!/usr/bin/env python3
"""LXST reference telephone for the Kestrel call integration test.

Runs the real ``LXST.Primitives.Telephony.Telephone`` (LXST 0.6) on RNS with a
TCPServerInterface, with the audio parts (sound cards, mixers, codecs)
replaced by stubs, so the signalling and the frame format are the reference
code's own. JSON lines on stdout (``ready``, ``ringing``, ``established``,
``ended``, ``frame``); commands on stdin: ``call`` (identity hash and public
key of the Dart phone), ``answer``, ``hangup``, ``send_frame`` (hex payload
after the codec byte, sent through LXST's Packetizer as a Codec2 frame).

Needs ``tools/.venv`` with rns and ``pip install --no-deps lxst==0.6.2 numpy``.
"""

import json
import os
import socket
import sys
import tempfile
import threading
import types

OUT = sys.stdout
sys.stdout = sys.stderr
LOCK = threading.Lock()


def emit(event, **kw):
    kw["event"] = event
    with LOCK:
        OUT.write(json.dumps(kw) + "\n")
        OUT.flush()


# Stub modules LXST imports for audio, before importing it.
sys.modules["pycodec2"] = types.ModuleType("pycodec2")
for name in ("soundcard", "pyaudioop"):
    sys.modules.setdefault(name, types.ModuleType(name))

import RNS  # noqa: E402
import LXST.Primitives.Telephony as T  # noqa: E402
from LXST import Network  # noqa: E402
from LXST.Codecs import Codec2  # noqa: E402


class _Meta(type):
    # class constants such as Codec2.CODEC2_3200 or Opus.PROFILE_VOICE_MEDIUM
    def __getattr__(cls, name):
        return 0


class _Stub(metaclass=_Meta):
    def __init__(self, *a, **kw):
        self.running = False
        self.should_run = False
        self.muted = False
        self.gain = 0.0
        self.buffer_max_height = 0
        self.autostart_min = 0
        self.streaming = False
        self.reference_outs = []
        self.codec = None

    def __getattr__(self, name):
        return lambda *a, **kw: None


# codec objects only travel into the stubbed pipelines
for name in ("LineSink", "LineSource", "Mixer", "Pipeline", "ToneSource",
             "OpusFileSource", "BandPass", "AGC", "EchoSuppressor",
             "Codec2", "Opus"):
    setattr(T, name, _Stub)


class _LinkSource:
    """Replaces LXST's LinkSource: reports frames, keeps signalling."""

    def __init__(self, link, signalling_receiver, sink=None):
        self.receiver = signalling_receiver
        link.set_packet_callback(self._packet)

    def _packet(self, data, packet):
        unpacked = RNS.vendor.umsgpack.unpackb(data)
        if Network.FIELD_FRAMES in unpacked:
            emit("frame", hex=unpacked[Network.FIELD_FRAMES].hex())
        if Network.FIELD_SIGNALLING in unpacked:
            Network.SignallingReceiver._packet(self.receiver, None, packet, unpacked)


T.LinkSource = _LinkSource


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def main():
    port = free_port()
    d = tempfile.mkdtemp(prefix="kestrel-lxst-")
    with open(os.path.join(d, "config"), "w") as f:
        f.write(f"""[reticulum]
  enable_transport = No
  share_instance = No
[logging]
  loglevel = 2
[interfaces]
  [[IT]]
    type = TCPServerInterface
    interface_enabled = True
    listen_ip = 127.0.0.1
    listen_port = {port}
""")
    RNS.Transport.STAMP_DESTINATIONS = False
    RNS.Transport.STAMPS_ENFORCED = False
    RNS.Reticulum(configdir=d, loglevel=RNS.LOG_WARNING)
    identity = RNS.Identity()
    phone = T.Telephone(identity, ring_time=30)
    phone.set_busy_tone_time(0)  # the busy tone would hold the signal thread
    phone.set_ringing_callback(lambda i: emit("ringing", identity=i.hash.hex()))
    phone.set_established_callback(lambda i: emit(
        "established", profile=phone.active_profile))
    phone.set_ended_callback(lambda i: emit("ended", reason="ended"))
    phone.set_busy_callback(lambda i: emit("ended", reason="busy"))
    phone.set_rejected_callback(lambda i: emit("ended", reason="rejected"))
    received = phone.signalling_received

    def signalled(signals, source):
        emit("signals", signals=signals)
        received(signals, source)

    phone.signalling_received = signalled
    emit("ready", port=port, identity=identity.hash.hex(),
         public_key=identity.get_public_key().hex())

    for line in sys.stdin:
        cmd = json.loads(line)
        c = cmd["cmd"]
        if c == "announce":
            phone.announce()
        elif c == "call":
            remote = RNS.Identity(create_keys=False)
            remote.load_public_key(bytes.fromhex(cmd["public_key"]))
            profile = cmd.get("profile")
            threading.Thread(target=phone.call, args=(remote,),
                             kwargs={"profile": profile}, daemon=True).start()
        elif c == "answer":
            remote = phone.active_call.get_remote_identity()
            threading.Thread(target=phone.answer, args=(remote,), daemon=True).start()
        elif c == "hangup":
            phone.hangup()
        elif c == "send_frame":
            packetizer = Network.Packetizer(phone.active_call)
            codec = Codec2.__new__(Codec2)
            packetizer.source = types.SimpleNamespace(codec=codec)
            packetizer.handle_frame(bytes.fromhex(cmd["hex"]))
        elif c == "profile":
            emit("profile", profile=phone.active_profile)


if __name__ == "__main__":
    main()
