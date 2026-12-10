# CodePad 的 R8 精简规则。
#
# 教训（1.20.3 及更早的 release 包）：Python 通过反射调用这些内部类的方法，
# R8 从静态代码里看不到调用点，直接把它们当死代码删了 —— 表现是
#   · input() 抛 AttributeError: 'PyInput' object has no attribute 'readLine'
#   · print 出来的东西「脚本跑完了但一个字都没有」
# 所以必须显式保留。
-keep class com.codepad.codepad.PythonBridge$PyInput { *; }
-keep class com.codepad.codepad.PythonBridge$PyWriter { *; }

# Chaquopy 自己的类也不能动
-keep class com.chaquo.python.** { *; }
