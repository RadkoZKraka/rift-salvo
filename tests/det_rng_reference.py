"""Reference implementation of DetRng (scripts/det_rng.gd), used to produce the
test vectors in tests/test_rng.gd. Run: python3 tests/det_rng_reference.py"""
MASK = 0xFFFFFFFF


def hash32(text: str) -> int:
    h = 2166136261                      # FNV-1a 32-bit offset basis
    for b in text.encode("utf-8"):
        h = ((h ^ b) * 16777619) & MASK  # FNV prime
    # murmur3 fmix32 finaliser (avalanche)
    h ^= h >> 16
    h = (h * 0x85EBCA6B) & MASK
    h ^= h >> 13
    h = (h * 0xC2B2AE35) & MASK
    h ^= h >> 16
    return h


def key(seed: int, domain: str, event_id: str, index: int) -> str:
    return "%d/%s/%s/%d" % (seed, domain, event_id, index)


def roll(seed: int, domain: str, event_id: str, index: int = 0) -> float:
    return hash32(key(seed, domain, event_id, index)) / 4294967296.0


VECTORS = [
    (666, "perk_draft", "L0_W5", 0),
    (666, "artifact_offer", "L0_W10", 0),
    (666, "pickup_drop", "L0_W3_E12", 0),
    (666, "pickup_kind", "L0_W3_E12", 0),
    (666, "critical_hit", "A154_P2", 0),
    (666, "plating", "H82", 0),
    (666, "formation_pattern", "L0_W7", 0),
    (20261214, "perk_draft", "L0_W0", 0),
    (0, "", "", 0),
    (4294967295, "zażółć", "gęślą_jaźń", 7),
]

if __name__ == "__main__":
    for v in VECTORS:
        print('[%d, "%s", "%s", %d, %d],  # %.10f' % (v[0], v[1], v[2], v[3], hash32(key(*v)), roll(*v)))
