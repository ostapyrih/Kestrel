# Changelog

## 1.6.2+3

- **LXST telephony:** `Telephone` runs the `lxst.telephony` destination of an identity and places
  and takes calls over a link: ringing, busy / rejected, profile and mode negotiation, ring and
  answer timeouts, audio frames (`{1: codec byte + payload}`) in both directions. Audio capture and
  codecs stay with the app. Wire-compatible with LXST 0.6 (`Primitives/Telephony.py`), tested
  against the reference telephone both ways.

## 1.6.2+2

- **Radio airtime:** while an internet interface is online, path requests and path-less packets
  reach a radio interface (below 50 kbit/s, e.g. RNode) only once the internet has not found the
  destination for `TransportConfig.radioAfter` (5 s), then with a growing gap (2 → 30 min) until a
  path is known; an announce identical to one sent on the radio in the last 10 minutes is not
  repeated there. Packets with a known path, path responses and everything without internet are
  unchanged. Not part of Python RNS, which broadcasts on every interface.
- **Internet paths first:** a destination heard over both the internet and a radio keeps the
  internet path whatever the hop count; the radio path is kept aside and used while the internet
  interface is offline.
- **Channel / Buffer:** `link.channel` gives reliable, ordered messages over a link in both
  directions; `ChannelReader` / `ChannelWriter` stream bytes over it (bz2-compressed chunks, EOF).
  Wire-compatible with `RNS.Channel` / `RNS.Buffer`, tested against Python RNS 1.6.2 both ways.
- **GROUP destinations:** `Destination.group(...)` with a shared symmetric key (`createKeys`,
  `loadPrivateKey`, `privateKey`); hash and tokens match the reference.
- **Paper messages:** `LxmRouter.paperMessage` writes an `lxm://` URI (one QR code),
  `LxmRouter.ingestPaperUri` imports one; `LXMessage.paperPacked` / `paperUri` /
  `decodePaperUri`. URIs match Python LXMF 1.3.2 byte for byte.
- `LxmRouter.sendPacked` queues a message another holder of the same identity already packed
  (bytes and hash unchanged, so the recipient dedupes copies that arrive another way).
- `NomadClient.fetch` takes any request data (`Map<String, Object?>`), so pages can load
  images from a node's `/media` handler (`nomadMediaRequestData`), which allows file-sized
  responses.
- `Reticulum.heard` / `Transport.heard`: every valid announce on every interface, including
  the copies `announces` skips because the path table already has them (the same announce over
  TCP and then over LoRa). For "who is heard on this radio" lists.
- `RNodeInterface` accepts a TX power the firmware capped at the board maximum (the
  firmware reports the value it uses); only a higher reported power is a mismatch.

## 1.6.2+1

- Resources larger than 16 KiB are decrypted, decompressed and hashed on a background
  isolate, so receiving a large page or file no longer blocks the caller's isolate
  (Flutter UI thread).

## 1.6.2

First release on pub.dev, implementing **RNS 1.6.2** and **LXMF 1.3.2**. The version of this
package follows the RNS release it implements.

- Identities, destinations, packets, announces with proof-of-work stamps, ratchets.
- Client Transport: path requests (with stamps), routing via transport nodes, proofs, receipts.
- Links: request/response, identify, MTU discovery, resources (bz2), and stamped link requests
  as required by RNS 1.6.2 nodes.
- Interfaces: TCP client and RNode (LoRa) over a pluggable byte pipe.
- LXMF: messages, `LxmRouter` (opportunistic, direct, via propagation node, inbox sync), LXMF
  1.3.2 stamps.
- NomadNet page and file client.

Earlier versions were developed inside the Kestrel app as `kestrel_rns` 0.1.x.
