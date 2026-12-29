package app.focuscore.planner

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import org.json.JSONObject

private const val SYNC_JOB = 1
private val JSONObject.pendingWrites get() = optBoolean("syncPending") && optString("url").isNotEmpty()

/** The persisted job carries no plan data. A cold start waits for DayApp to open the local queue. */
class PendingSyncJob : JobService() {
    private val recovery get() = (application as DayApp).syncRecovery
    private lateinit var parameters: JobParameters

    override fun onStartJob(params: JobParameters): Boolean {
        parameters = params
        return recovery.start(this)
    }

    override fun onStopJob(params: JobParameters) = recovery.stop(this)

    internal fun finish(retry: Boolean) = jobFinished(parameters, retry)
}

/** All transitions, including network callbacks and job completion, run on the main thread. */
internal class SyncRecovery(private val app: DayApp) {
    private val scheduler by lazy { app.getSystemService(JobScheduler::class.java) }
    private val connectivity by lazy { app.getSystemService(ConnectivityManager::class.java) }
    private var scheduled: Boolean? = null
    private var job: PendingSyncJob? = null
    private var visible = true // The engine starts in the foreground.
    private var wasForeground: Boolean? = null
    private var hosted = false
    private var draining = false
    private var watching = false
    private var network: Network? = null
    private var validated = false

    private val timeout = Runnable {
        finish(retry = true)
        app.reconcile()
    }
    private val endDrain = Runnable {
        draining = false
        app.reconcile()
    }

    fun start(service: PendingSyncJob): Boolean {
        if (app.openError != null || app.view?.pendingWrites == false) {
            scheduled = false
            return false
        }
        scheduled = true
        job = service
        // Allow a short exchange and a retry. Android applies backoff if writes remain.
        app.main.postDelayed(timeout, 35_000)
        app.reconcile()
        return true
    }

    fun stop(service: PendingSyncJob): Boolean {
        if (job !== service) return false
        app.main.removeCallbacks(timeout)
        job = null
        val retry = app.view?.pendingWrites != false && app.openError == null
        scheduled = retry
        app.reconcile()
        return retry
    }

    fun openFailed() = finish(retry = false)

    private fun finish(retry: Boolean) {
        val service = job ?: return
        app.main.removeCallbacks(timeout)
        job = null
        scheduled = retry
        service.finish(retry)
    }

    private fun schedule(pending: Boolean) {
        // Never replace a running job or reset its backoff for each new edit.
        if (scheduled == null) scheduled = scheduler.getPendingJob(SYNC_JOB) != null
        if (pending == scheduled) return
        if (!pending) {
            if (job != null) finish(retry = false) else scheduler.cancel(SYNC_JOB)
            scheduled = false
            return
        }
        val request = JobInfo.Builder(SYNC_JOB, ComponentName(app, PendingSyncJob::class.java))
            .setPersisted(true)
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setMinimumLatency(5_000)
            .setBackoffCriteria(30_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
            .build()
        scheduled = scheduler.schedule(request) == JobScheduler.RESULT_SUCCESS
    }

    private val recheck = Runnable {
        if (watching) app.send(command("recheckSync"), failure = {})
    }

    // Default network handovers can deliver loss, availability and validation together.
    private fun recheckSoon() {
        app.main.removeCallbacks(recheck)
        app.main.postDelayed(recheck, 350)
    }

    private val changes = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(candidate: Network) {
            if (!watching || candidate == network) return
            network = candidate
            validated = false
            recheckSoon()
        }

        override fun onLost(candidate: Network) {
            if (!watching || candidate != network) return
            network = null
            validated = false
            recheckSoon()
        }

        override fun onCapabilitiesChanged(candidate: Network, capabilities: NetworkCapabilities) {
            if (!watching || candidate != network) return
            val ready = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            if (ready != validated) {
                validated = ready
                recheckSoon()
            }
        }
    }

    fun update(state: JSONObject, live: Boolean) {
        val pending = state.pendingWrites
        schedule(pending)
        val foreground = app.listener != null
        // Let the final notification action send immediately while this process
        // survives. A persisted job owns retries if Android kills it or we go offline.
        if (!pending || foreground || live || job != null || state.optString("status") != "Sending") {
            app.main.removeCallbacks(endDrain)
            draining = false
        } else if (hosted) {
            draining = true
            app.main.postDelayed(endDrain, 15_000)
        }
        hosted = foreground || live
        val active = hosted || job != null || draining
        val returning = foreground && wasForeground == false
        wasForeground = foreground
        val waking = active && !visible
        if (visible != active) {
            visible = active
            app.send(command("visible").put("value", visible))
        }
        val watch = active && state.optString("url").isNotEmpty()
        if (watch != watching) {
            watching = watch
            if (watch) {
                network = connectivity.activeNetwork
                validated = network?.let { connectivity.getNetworkCapabilities(it) }
                    ?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
                connectivity.registerDefaultNetworkCallback(changes, app.main)
            } else {
                app.main.removeCallbacks(recheck)
                connectivity.unregisterNetworkCallback(changes)
            }
        }
        if (watch && (returning || waking)) recheckSoon()
    }
}
