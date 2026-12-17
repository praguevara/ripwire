package com.example.geo

import com.example.util.Helper
import com.example.util.{Labels, Missing => Renamed}
import scala.collection.mutable._

// Scala 2 brace syntax: a trait, a class with a companion object, a case class.
trait Shape extends Named with Serializable {
  def area: Double
  def scale(k: Double): Shape
}

class Circle(val r: Double) extends Base[Double](r) with Shape with com.example.util.Tagged {
  def area: Double = Helper.square(r) * math.Pi

  def scale(k: Double): Shape = new Circle(clamp(r * k))

  private def clamp(x: Double): Double = {
    if (x < 0) 0.0 else x
  }

  def bigger(other: Circle): Circle = this pick other

  def pick(other: Circle): Circle = if (other.r > r) other else this

  // a paren-less member access: `other.area` may be a field read or a nullary call, and is NOT an edge
  def sameArea(other: Circle): Boolean = other.area == area
}

object Circle {
  def apply(r: Double): Circle = new Circle(r)

  val Unit: Circle = Circle(1.0)

  type Radius = Double

  def labelled(c: Circle): String = Labels.render[Circle](c)
}

case class Point(x: Int, y: Int)

abstract class Base[A](seed: A)

trait Named
