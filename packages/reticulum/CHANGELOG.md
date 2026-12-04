# Changelog

## Unreleased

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
