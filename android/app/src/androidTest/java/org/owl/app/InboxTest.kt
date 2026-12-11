package org.owl.app

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class InboxTest {
    @Test
    fun deliveryIsScopedAndDeduplicated() = runBlocking<Unit> {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val database = Room.inMemoryDatabaseBuilder(context, OwlDatabase::class.java).build()
        try {
            val scope = AccountScope(server = "owl.example.ts.net", account = "example.ts.net/1", installation = "one")
            suspend fun receive(server: String = scope.server, account: String = scope.account) =
                database.receive("""{"aps":{"alert":"Hello"},"owl":{"v":1,"id":"1","server":"$server","account":"$account"}}""")

            assertNull(receive())
            database.activate(scope)
            assertNull(receive(server = "other.example.ts.net"))
            assertNull(receive(account = "example.ts.net/2"))
            assertNotNull(receive())
            assertNull(receive())
            assertEquals("Hello", database.inbox().inbox().first().single().alert().getString("body"))
            val next = scope.copy(account = "example.ts.net/2", installation = "two")
            database.activate(next)
            assertEquals(emptyList<InboxItem>(), database.inbox().inbox().first())
            assertNull(receive())
            assertNotNull(receive(account = next.account))
            database.signOut()
            assertEquals(emptyList<InboxItem>(), database.inbox().inbox().first())
            assertNull(receive(account = next.account))
        } finally {
            database.close()
        }
    }
}
