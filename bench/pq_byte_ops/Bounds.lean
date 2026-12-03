import Std.Tactic

namespace PqByteOps

abbrev Byte := Fin 256

def pack : List Byte → Nat
  | [] => 0
  | b :: bs => b.val + 256 * pack bs

theorem pack_lt (xs : List Byte) : pack xs < 256 ^ xs.length := by
  induction xs with
  | nil => decide
  | cons b bs ih =>
    simp only [pack, List.length_cons, Nat.pow_succ]
    have hb := b.isLt
    omega

theorem pack_injective (xs ys : List Byte) (len : xs.length = ys.length)
    (h : pack xs = pack ys) : xs = ys := by
  induction xs generalizing ys with
  | nil => simpa using len.symm
  | cons b bs ih =>
    cases ys with
    | nil => simp at len
    | cons c cs =>
      simp only [List.length_cons, Nat.succ.injEq] at len
      simp only [pack] at h
      have hb := b.isLt
      have hc := c.isLt
      have heads : b.val = c.val := by omega
      have tails : pack bs = pack cs := by omega
      rw [Fin.ext heads, ih cs len tails]

theorem full_word_fits (xs : List Byte) (size : xs.length = 25) :
    pack xs < 2 ^ 200 := by
  have h := pack_lt xs
  rw [size] at h
  exact h

theorem final_word_fits (xs : List Byte) (size : xs.length = 4) :
    pack xs < 2 ^ 32 := by
  have h := pack_lt xs
  rw [size] at h
  exact h

def sameBytes : List Byte → List Byte → Bool
  | [], [] => true
  | x :: xs, y :: ys => x == y && sameBytes xs ys
  | _, _ => false

theorem sameBytes_iff (xs ys : List Byte) : sameBytes xs ys = true ↔ xs = ys := by
  induction xs generalizing ys with
  | nil => cases ys <;> simp [sameBytes]
  | cons x xs ih => cases ys <;> simp [sameBytes, ih]

end PqByteOps
