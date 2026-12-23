"""Vérifie le découpage du tour d'un village. Sans réseau : python tests/test_calcul.py"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "prepa"))
from calcul import regrouper  # noqa: E402

A, B, C = "A", "B", "C"
assert regrouper([A] * 10 + [B] * 10) == [(A, 0, 10), (B, 10, 10)]
assert regrouper([A] * 4 + [B] * 10 + [A] * 6) == [(B, 4, 10), (A, 14, 10)], "le tour est fermé"
assert regrouper([A] * 10 + [C] * 2 + [A] * 5 + [B] * 10) == [(A, 0, 17), (B, 17, 10)], "un petit passage disparaît"
assert regrouper([A] * 20) == [(A, 0, 20)], "un seul voisin"
for suite in ([C] * 2 + [A] * 9 + [B] * 9, [A] * 9 + [B] * 9 + [C] * 2, [None] * 8 + [A] * 3 + [B] * 8):
    r = regrouper(suite)
    assert sum(n for *_, n in r) == len(suite) and C not in [v for v, *_ in r] and len(r) == 2, r
print("DÉCOUPAGE OK")
