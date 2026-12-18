@file:JvmName("InjektKt")

package uy.kohesive.injekt

import uy.kohesive.injekt.api.InjektScope

val Injekt: InjektScope = InjektScope()

inline fun <reified T : Any> injectLazy(): Lazy<T> = lazy { Injekt.getInstance(T::class.java) }
