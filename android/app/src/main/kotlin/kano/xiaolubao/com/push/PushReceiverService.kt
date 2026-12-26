package kano.xiaolubao.com.push

import android.app.AlarmManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import androidx.core.content.ContextCompat
import java.io.IOException
import kotlin.concurrent.thread
import kotlin.random.Random

class PushReceiverService : Service() {
    private var worker: Thread? = null

    companion object {
        fun start(context: Context) {
            val engine = context.push
            if (!engine.allowed || engine.running) return
            try {
                ContextCompat.startForegroundService(context, Intent(context, PushReceiverService::class.java))
            } catch (_: IllegalStateException) {
                engine.state("stopped", "background")
                context.remindToReconnect(true)
            } catch (_: SecurityException) {
                engine.state("stopped", "permission")
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!push.allowed) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (worker != null) return START_NOT_STICKY
        createPushChannels()
        try {
            startForeground(SERVICE_ID, serviceNotification())
        } catch (_: RuntimeException) {
            push.state("stopped", "background")
            remindToReconnect(true)
            stopSelf()
            return START_NOT_STICKY
        }
        push.running = true
        push.state("starting")
        remindToReconnect(false)
        worker = thread(name = "kano-push-poll") { runLoop() }
        return START_NOT_STICKY
    }

    private fun runLoop() {
        var backoff = 1000L
        try {
            while (!Thread.currentThread().isInterrupted && push.allowed) {
                try {
                    if (push.pending) {
                        push.retryRegistration()?.get()
                        if (push.pending) throw IOException()
                    }
                    push.poll()
                    backoff = 1000L
                } catch (e: InterruptedException) {
                    throw e
                } catch (e: Exception) {
                    if (!push.allowed || Thread.currentThread().isInterrupted) break
                    val reason = when {
                        push.pending -> "registration"
                        e is IOException -> "network"
                        else -> "delivery"
                    }
                    push.state("retry", reason)
                    Thread.sleep(backoff + Random.nextLong(500))
                    backoff = (backoff * 2).coerceAtMost(60000L)
                }
            }
            if (!push.allowed) stopSelf()
        } catch (_: InterruptedException) {
            // The service was stopped while waiting to retry.
        }
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Android 15 limits background dataSync time. Wait for user action.
        push.state("stopped", "timeout")
        stopSelf()
        remindToReconnect(push.enabled)
    }

    override fun onDestroy() {
        push.running = false
        worker?.interrupt()
        push.cancelPoll()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?) = null
}

class PushKeepAliveReceiver : BroadcastReceiver() {
    companion object {
        private const val INTERVAL = 15 * 60 * 1000L
        private const val JOB_ID = 7312

        private fun alarm(context: Context): PendingIntent {
            val intent = Intent(context, PushKeepAliveReceiver::class.java)
                .setAction("${context.packageName}.PUSH_KEEPALIVE")
            return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
        }

        fun schedule(context: Context) {
            val jobs = context.getSystemService(JobScheduler::class.java)
            if (jobs.getPendingJob(JOB_ID) == null) {
                jobs.schedule(JobInfo.Builder(JOB_ID, ComponentName(context, PushHealthJob::class.java))
                    .setPeriodic(INTERVAL).setPersisted(true).build())
            }
            val alarms = context.getSystemService(AlarmManager::class.java)
            val at = SystemClock.elapsedRealtime() + INTERVAL
            val pending = alarm(context)
            if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
                try {
                    alarms.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pending)
                    return
                } catch (_: SecurityException) {
                    // Access can change between the permission check and scheduling.
                }
            }
            alarms.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pending)
        }

        fun cancel(context: Context) {
            context.getSystemService(JobScheduler::class.java).cancel(JOB_ID)
            context.getSystemService(AlarmManager::class.java).cancel(alarm(context))
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (!context.push.enabled) return
        schedule(context)
        if (!context.push.allowed || context.push.running) return
        val boot = intent.action == Intent.ACTION_BOOT_COMPLETED
        val replaced = intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        if (Build.VERSION.SDK_INT < 31 || replaced || (boot && Build.VERSION.SDK_INT < 35)) {
            PushReceiverService.start(context)
        } else {
            context.remindToReconnect(true)
        }
    }
}

class PushHealthJob : JobService() {
    companion object {
        private const val STOP_JOB = 7313

        fun retryWhenOnline(context: Context) {
            val jobs = context.getSystemService(JobScheduler::class.java)
            if (jobs.getPendingJob(STOP_JOB) == null) {
                jobs.schedule(JobInfo.Builder(STOP_JOB, ComponentName(context, PushHealthJob::class.java))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true).build())
            }
        }
    }

    override fun onStartJob(params: JobParameters): Boolean {
        if (params.jobId == STOP_JOB) {
            if (!push.unsubscribing) return false
            val attempt = push.retryRegistration() ?: return false
            thread(name = "kano-push-unsubscribe") {
                try {
                    attempt.get()
                } finally {
                    jobFinished(params, push.unsubscribing)
                }
            }
            return true
        }
        // A scheduled job is not a foreground-service launch exemption.
        if (push.allowed && !push.running) {
            push.state("stopped", "background")
            remindToReconnect(true)
        }
        return false
    }

    override fun onStopJob(params: JobParameters) = params.jobId == STOP_JOB && push.unsubscribing
}
