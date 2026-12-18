package uy.kohesive.injekt.api

import java.lang.reflect.ParameterizedType
import java.lang.reflect.Type
import java.util.concurrent.ConcurrentHashMap

interface TypeReference<T> {
    val type: Type
}

abstract class FullTypeReference<T> protected constructor() : TypeReference<T> {
    override val type: Type =
        (javaClass.genericSuperclass as ParameterizedType).actualTypeArguments[0]
}

interface InjektFactory {
    fun <R : Any> getInstance(forType: Type): R
    fun <R : Any> getInstance(forType: TypeReference<R>): R = getInstance(forType.type)
    fun <R : Any> getInstanceOrNull(forType: Type): R?
    fun <R : Any> getInstanceOrNull(forType: TypeReference<R>): R? = getInstanceOrNull(forType.type)
}

interface InjektRegistrar {
    fun <T : Any> addSingleton(forType: TypeReference<T>, singleInstance: T)
}

open class InjektScope : InjektFactory, InjektRegistrar {
    private val instances = ConcurrentHashMap<Type, Any>()

    fun <T : Any> register(clazz: Class<T>, instance: T) {
        instances[clazz] = instance
    }

    override fun <T : Any> addSingleton(forType: TypeReference<T>, singleInstance: T) {
        instances[forType.type] = singleInstance
    }

    @Suppress("UNCHECKED_CAST")
    override fun <R : Any> getInstance(forType: Type): R {
        return instances[forType] as? R
            ?: throw IllegalStateException("No Injekt binding for $forType")
    }

    @Suppress("UNCHECKED_CAST")
    override fun <R : Any> getInstanceOrNull(forType: Type): R? = instances[forType] as? R

    inline fun <reified T : Any> get(): T = getInstance(T::class.java)
}

abstract class InjektMain {
    open fun InjektRegistrar.registerInjectables() = Unit
}
