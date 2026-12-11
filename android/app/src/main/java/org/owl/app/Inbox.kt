package org.owl.app

import android.content.Context
import androidx.room.Dao
import androidx.room.Database
import androidx.room.Entity
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.withTransaction
import kotlinx.coroutines.flow.Flow
import org.json.JSONObject

@Entity
data class AccountScope(
    @PrimaryKey val slot: Int = 0,
    val server: String,
    val account: String,
    val installation: String,
)

@Entity(primaryKeys = ["server", "account", "id"])
data class InboxItem(
    val server: String,
    val account: String,
    val id: String,
    val receivedAt: Long,
    val payload: String,
) {
    fun alert(): JSONObject {
        val alert = JSONObject(payload).getJSONObject("aps").opt("alert")
        return when (alert) {
            is JSONObject -> alert
            is String -> JSONObject().put("body", alert)
            else -> JSONObject()
        }
    }
}

@Dao
interface InboxDao {
    @Query("SELECT * FROM AccountScope WHERE slot = 0")
    suspend fun scope(): AccountScope?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun saveScope(scope: AccountScope)

    @Query("DELETE FROM AccountScope")
    suspend fun deleteScope()

    @Query("SELECT InboxItem.* FROM InboxItem JOIN AccountScope USING(server, account) ORDER BY receivedAt DESC")
    fun inbox(): Flow<List<InboxItem>>

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insert(item: InboxItem): Long

    @Query("DELETE FROM InboxItem")
    suspend fun clear()
}

@Database(entities = [AccountScope::class, InboxItem::class], version = 1, exportSchema = false)
abstract class OwlDatabase : RoomDatabase() {
    abstract fun inbox(): InboxDao

    suspend fun activate(scope: AccountScope) = withTransaction {
        val dao = inbox()
        if (dao.scope() != scope) dao.clear()
        dao.saveScope(scope)
    }

    suspend fun signOut() = withTransaction {
        inbox().deleteScope()
        inbox().clear()
    }

    suspend fun receive(payload: String): InboxItem? {
        val message = JSONObject(payload)
        message.getJSONObject("aps")
        val owl = message.getJSONObject("owl")
        if (owl.optInt("v") != 1) return null
        val item = InboxItem(
            owl.getString("server"), owl.getString("account"), owl.getString("id"),
            System.currentTimeMillis(), payload,
        )
        if (item.id.isEmpty()) return null
        return withTransaction {
            val scope = inbox().scope()
            if (scope == null || scope.server != item.server || scope.account != item.account) return@withTransaction null
            if (inbox().insert(item) == -1L) null else item
        }
    }

    companion object {
        @Volatile private var instance: OwlDatabase? = null

        fun get(context: Context): OwlDatabase = instance ?: synchronized(this) {
            instance ?: Room.databaseBuilder(context.applicationContext, OwlDatabase::class.java, "owl.db")
                .build().also { instance = it }
        }
    }
}
