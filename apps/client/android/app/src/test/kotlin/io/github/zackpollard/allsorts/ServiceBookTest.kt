package io.github.zackpollard.allsorts

import org.junit.Assert.assertEquals
import org.junit.Test

class ServiceBookTest {
    private val service = 0
    private val asked = mutableListOf<String>()

    /** What Android has been asked, has not answered, and has not been told to forget. One name is in it once for each. */
    private val open = mutableListOf<String>()
    private var mostOpen = 0
    private val told = mutableListOf<List<ServiceNotice>>()

    /** What is to happen, and when. */
    private val plans = mutableListOf<Pair<Long, () -> Unit>>()
    private var now = 0L
    private val sut = ServiceBook<Int>(
        ask = { name, _ ->
            asked += name
            open += name
            mostOpen = maxOf(mostOpen, open.size)
        },
        takeBack = { open -= it },
        later = { delay, work -> plans += now + delay to work },
        tell = { told += it.toList() },
    )

    private fun newNotice(port: Int, address: String = "192.168.1.20") = ServiceNotice(listOf(address), port, mapOf("id" to "$port"))

    private fun answer(name: String, notice: ServiceNotice?) {
        open -= name
        sut.answer(name, notice)
    }

    private fun pass(seconds: Int) {
        val end = now + seconds * 1_000
        while (true) {
            val next = plans.filter { it.first <= end }.minByOrNull { it.first } ?: break
            plans -= next
            now = next.first
            next.second()
        }
        now = end
    }

    @Test
    fun `asks about one after the other, and tells what it knows so far`() {
        sut.find("one", service)
        sut.find("two", service)
        assertEquals(listOf("one"), asked)

        answer("one", newNotice(1))
        answer("two", newNotice(2))

        assertEquals(listOf("one", "two"), asked)
        assertEquals(listOf(listOf(newNotice(1)), listOf(newNotice(1), newNotice(2))), told)
    }

    @Test
    fun `says what it knows also when nothing is new, for whoever has just begun to look`() {
        sut.report()
        sut.find("one", service)
        answer("one", newNotice(1))
        sut.report()

        assertEquals(listOf(emptyList(), listOf(newNotice(1)), listOf(newNotice(1))), told)
    }

    @Test
    fun `notices another address by itself, and is quiet when nothing is new`() {
        sut.find("one", service)
        answer("one", newNotice(1))

        pass(10)
        answer("one", newNotice(1))
        pass(10)
        answer("one", newNotice(1, address = "192.168.1.99"))

        assertEquals(listOf("one", "one", "one"), asked)
        assertEquals(listOf(listOf(newNotice(1)), listOf(newNotice(1, address = "192.168.1.99"))), told)
    }

    @Test
    fun `forgets who is gone, and whatever is said about it afterwards`() {
        sut.find("one", service)
        answer("one", newNotice(1))
        pass(10)

        sut.lose("one")
        answer("one", newNotice(1))
        pass(30)

        assertEquals(emptyList<ServiceNotice>(), told.last())
        assertEquals(listOf("one", "one"), asked)
    }

    @Test
    fun `does not ask about one that has gone before its turn`() {
        sut.find("one", service)
        sut.find("two", service)
        sut.lose("two")
        answer("one", newNotice(1))

        assertEquals(listOf("one"), asked)
    }

    @Test
    fun `says nothing when somebody goes of whom it knew nothing`() {
        sut.find("one", service)
        sut.lose("one")
        sut.lose("two")

        assertEquals(emptyList<List<ServiceNotice>>(), told)
    }

    @Test
    fun `goes on with the next one when nobody answers`() {
        sut.find("silent", service)
        sut.find("two", service)
        pass(1)
        assertEquals(listOf("silent"), asked)

        pass(1)

        assertEquals(listOf("silent", "two"), asked)
    }

    @Test
    fun `forgets who does not answer any more, but not at once, and goes on asking`() {
        sut.find("one", service)
        answer("one", newNotice(1))
        pass(19)
        assertEquals(listOf(listOf(newNotice(1))), told)

        pass(1)
        assertEquals(listOf(listOf(newNotice(1)), emptyList()), told)

        pass(10)
        answer("one", newNotice(1))
        assertEquals(listOf(newNotice(1)), told.last())
        assertEquals(listOf("one", "one", "one", "one"), asked)
    }

    @Test
    fun `an answer that comes late still counts, and the service is asked about again`() {
        sut.find("one", service)
        pass(5)

        answer("one", newNotice(1))
        pass(5)

        assertEquals(listOf(listOf(newNotice(1))), told)
        assertEquals(listOf("one", "one"), asked)
    }

    @Test
    fun `a late answer does not close the question about another one`() {
        sut.find("silent", service)
        sut.find("two", service)
        sut.find("three", service)
        pass(2)

        answer("silent", newNotice(1))

        assertEquals(listOf("silent", "two"), asked)
    }

    @Test
    fun `has the whole time for each question`() {
        sut.find("one", service)
        sut.find("two", service)
        pass(1)
        answer("one", newNotice(1))
        sut.find("three", service)

        pass(1)
        assertEquals(listOf("one", "two"), asked)

        pass(1)
        assertEquals(listOf("one", "two", "three"), asked)
    }

    @Test
    fun `listens to no more than a home can have`() {
        repeat(300) { sut.find("made up $it", service) }
        repeat(300) { answer(asked.last(), null) }

        assertEquals(200, asked.size)
    }

    @Test
    fun `takes in anew who is there already, however many there are`() {
        repeat(200) { sut.find("$it", service) }
        repeat(200) { answer(asked.last(), newNotice(it)) }

        sut.find("7", service)

        assertEquals("7", asked.last())
    }

    @Test
    fun `asks about the service as it was found last`() {
        val services = mutableListOf<Int>()
        val sut = ServiceBook<Int>({ _, service -> services += service }, {}, { _, _ -> }, {})

        sut.find("one", 1)
        sut.find("one", 2)
        sut.answer("one", newNotice(1))

        assertEquals(listOf(1, 2), services)
    }

    @Test
    fun `has only a few questions open, however many get no answer`() {
        repeat(200) { sut.find("silent $it", service) }
        pass(3_600)

        assertEquals(200, asked.toSet().size)
        assertEquals(6, mostOpen)
    }

    @Test
    fun `whoever does not answer keeps nobody else waiting`() {
        repeat(20) { sut.find("silent $it", service) }
        pass(45)

        sut.find("one", service)
        pass(1)
        assertEquals("one", asked.last())

        answer("one", newNotice(1))
        pass(10)
        assertEquals(2, asked.count { it == "one" })
    }

    @Test
    fun `gives a question time until all are asked again`() {
        sut.find("one", service)
        pass(9)
        assertEquals(listOf("one"), open)

        pass(1)
        assertEquals(listOf("one"), open)
        assertEquals(listOf("one", "one"), asked)
    }

    @Test
    fun `does not take back the one that it has just asked`() {
        sut.find("one", service)
        answer("one", newNotice(1))
        pass(9)
        sut.find("two", service)

        pass(1)
        assertEquals(listOf("two"), open)

        answer("two", newNotice(2))
        assertEquals(listOf("one", "two", "one"), asked)
        assertEquals(listOf(newNotice(1), newNotice(2)), told.last())
    }

    @Test
    fun `asks again when Android does not know, and forgets who stays unknown`() {
        sut.find("one", service)
        answer("one", null)
        pass(10)
        answer("one", newNotice(1))
        pass(10)
        answer("one", null)
        assertEquals(listOf(listOf(newNotice(1))), told)

        pass(10)

        assertEquals(listOf(listOf(newNotice(1)), emptyList()), told)
        assertEquals(listOf("one", "one", "one", "one"), asked)
    }

    @Test
    fun `asks anew about one that has come back, and takes the old question back`() {
        sut.find("one", service)
        pass(2)
        sut.lose("one")
        sut.find("one", service)
        assertEquals(listOf("one"), open)

        answer("one", newNotice(1))

        assertEquals(listOf("one", "one"), asked)
        assertEquals(listOf(listOf(newNotice(1))), told)
    }
}
