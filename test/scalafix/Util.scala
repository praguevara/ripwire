package com.example.util

object Helper {
  def square(x: Double): Double = x * x

  def cube(x: Double): Double = square(x) * x
}

object Labels {
  def render[A](a: A): String = a.toString
}

trait Tagged

// Decoy: `orphan` is defined and never called; `square` here is a second definition of the name
// Helper.square carries, on a different object.
object Decoy {
  def orphan(x: Double): Double = x

  def square(x: Double): Double = x + x
}
