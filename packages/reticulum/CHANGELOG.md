# Changelog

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
