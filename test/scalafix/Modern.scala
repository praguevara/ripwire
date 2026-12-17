package com.example.modern

import com.example.geo.*
import com.example.util.Helper as H

// Scala 3 indentation syntax: enum, given, extension, top-level def, end markers.
enum Color extends Named:
  case Red, Green
  def describe: String = paint(this)

def paint(c: Color): String =
  val shade = mix(c, c)
  shade.toString
end paint

def mix(a: Color, b: Color): Color =
  if a == b then a else b

extension (c: Circle)
  def diameter: Double = double(c.r)

def double(x: Double): Double = x * 2

given circleOrdering: Ordering[Circle] with
  def compare(a: Circle, b: Circle): Int = rank(a) - rank(b)

def rank(c: Circle): Int = c.r.toInt

class Ring(inner: Circle, outer: Circle) extends Shape:
  def area: Double = outer.area - inner.area
  def scale(k: Double): Shape = Ring(inner, outer)
end Ring
