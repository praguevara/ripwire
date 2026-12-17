object Cx3:
  def sw(x: Int): Int = x match
    case 1 => 10
    case 2 => 20
    case 3 => 30
    case _ => 0

  def bo(a: Boolean, b: Boolean, c: Boolean): Int =
    if a && b || c then 1 else 0

  def nl(xs: List[Int], ys: List[Int]): Int =
    var n = 0
    for i <- xs do
      for j <- ys do
        if i == j then n += 1
    n

  def tc(f: () => Unit, g: () => Unit): Unit =
    try f() catch case e: Exception => g()

  def tm(f: () => Unit, g: () => Unit): Unit =
    try f()
    catch
      case e: IllegalStateException => g()
      case e: Exception => g()

  def la(xs: List[Int]): List[Int] = xs.map(x => x + 1)
