package org.campusos.campusos

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.view.accessibility.AccessibilityNodeInfo as Node
import android.view.accessibility.AccessibilityWindowInfo as Window
import java.security.MessageDigest

/** One observation holds no Android objects or free-form page contents. */
internal data class PhoneFrame(
    val app: String, val window: Int, val targets: List<Target>, val revision: List<Byte>
) {
    data class Target(val caption: String, val action: Int, val path: String, val bounds: String)
}

internal class PhoneScreen(private val host: AccessibilityService) {
    fun unlocked() = host.getSystemService(PowerManager::class.java).isInteractive &&
        !host.getSystemService(KeyguardManager::class.java).isKeyguardLocked

    /** Read only the active application. The non-focusable task bar is a separate accessibility window. */
    fun foreground(): String? = runCatching {
        if (!unlocked()) return null
        val windows = host.windows
        if (windows.any { it.type == Window.TYPE_INPUT_METHOD }) return null
        val active = windows.singleOrNull { it.isActive } ?: return null
        if (active.type != Window.TYPE_APPLICATION || !active.isFocused ||
            windows.count { it.type == Window.TYPE_APPLICATION } != 1) return null
        active.root?.packageName?.toString()
    }.getOrNull()

    fun read(pkg: String): PhoneFrame? = inspect(pkg) { frame, _ -> frame }

    fun perform(expected: PhoneFrame, index: Int, value: String? = null): Boolean =
        inspect(expected.app) { current, nodes ->
            if (current != expected || foreground() != expected.app) return@inspect false
            val target = current.targets.getOrNull(index) ?: return@inspect false
            val node = nodes[index]
            if (!node.refresh() || !node.isVisibleToUser || !node.isEnabled || node.isPassword || node.isCheckable ||
                Build.VERSION.SDK_INT >= 34 && node.isAccessibilityDataSensitive ||
                PhoneLabels.blocked(node.contentDescription) || PhoneLabels.blocked(node.hintText) ||
                node.windowId != expected.window || node.packageName?.toString() != expected.app ||
                bounds(node) != target.bounds || node.actionList.none { it.id == target.action }) return@inspect false
            if (target.action == Node.ACTION_SET_TEXT) {
                if (!node.isEditable || !empty(node) || !PhoneLabels.writable(node.hintText) ||
                    value.isNullOrBlank() || value.length > 100 || PhoneLabels.blocked(value)) return@inspect false
                node.performAction(target.action, Bundle().apply {
                    putCharSequence(Node.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value)
                })
            } else {
                if (value != null || node.isEditable || PhoneLabels.blocked(node.text)) return@inspect false
                if (target.action == Node.ACTION_CLICK &&
                    (!node.isClickable || node.isLongClickable ||
                    PhoneLabels.navigation(node.text, node.contentDescription) != target.caption)) return@inspect false
                if (target.action != Node.ACTION_CLICK && !node.isScrollable) return@inspect false
                node.performAction(target.action)
            }
        } == true

    private fun empty(node: Node) = node.isShowingHintText || node.text.isNullOrEmpty()
    private fun bounds(node: Node) = Rect().apply { node.getBoundsInScreen(this) }.flattenToString()

    private fun <T> inspect(pkg: String, use: (PhoneFrame, List<Node>) -> T): T? = runCatching {
        if (Build.VERSION.SDK_INT < 30 || pkg == host.packageName || foreground() != pkg) return null
        val root = host.rootInActiveWindow ?: return null
        // Local-only page identity. A recycled row can keep its label, path and bounds
        // while the document underneath changes. Neither labels outside the fixed
        // vocabulary nor this digest are sent to the model.
        val revision = MessageDigest.getInstance("SHA-256")
        fun stamp(value: Any?) {
            val data = value?.toString().orEmpty()
            revision.update("${data.length}:$data".toByteArray())
        }
        val targets = mutableListOf<PhoneFrame.Target>()
        val nodes = mutableListOf<Node>()
        var visited = 0
        fun visit(node: Node, path: String, depth: Int) {
            require(++visited <= 320 && depth <= 28 && node.childCount <= 160)
            require(node.windowId == root.windowId && node.packageName?.toString() == pkg)
            require(!node.isPassword && !node.className.toString().contains("WebView", true))
            if (Build.VERSION.SDK_INT >= 34) require(!node.isAccessibilityDataSensitive)
            // A ViewPager can keep disabled actions from adjacent, off-screen
            // tabs in the hierarchy. Do not read their captions. Password,
            // web and system-sensitive flags above still reject the whole tree.
            if (node.isVisibleToUser || node.isFocused) {
                require(!PhoneLabels.blocked(node.contentDescription) && !PhoneLabels.blocked(node.hintText))
                if (!node.isEditable) require(!PhoneLabels.blocked(node.text))
            }
            if (node.isVisibleToUser) {
                stamp(path)
                stamp(node.className)
                stamp(bounds(node))
                stamp(node.isEnabled)
                stamp(node.isSelected)
                stamp(node.isChecked)
                stamp(node.isEditable)
                stamp(node.hintText)
                if (!node.isEditable) {
                    stamp(node.text)
                    stamp(node.contentDescription)
                }
            }
            fun add(caption: String, action: Int) {
                if (node.actionList.none { it.id == action }) return
                targets += PhoneFrame.Target(caption, action, path, bounds(node))
                nodes += node
            }
            if (node.isEnabled && node.isVisibleToUser && !node.isCheckable) {
                if (node.isEditable) {
                    if (empty(node) && PhoneLabels.writable(node.hintText)) add("填入文字", Node.ACTION_SET_TEXT)
                } else {
                    if (node.isClickable && !node.isLongClickable) {
                        PhoneLabels.navigation(node.text, node.contentDescription)?.let { add(it, Node.ACTION_CLICK) }
                    }
                    if (node.isScrollable) {
                        add("向下滚动", Node.ACTION_SCROLL_FORWARD)
                        add("向上滚动", Node.ACTION_SCROLL_BACKWARD)
                    }
                }
            }
            for (i in 0 until node.childCount) visit(requireNotNull(node.getChild(i)), "$path.$i", depth + 1)
        }
        visit(root, "", 0)
        val unique = targets.indices.filter { i -> targets.count { it.caption == targets[i].caption } == 1 }
        if (foreground() != pkg) return null
        val frame = PhoneFrame(pkg, root.windowId, unique.map { targets[it] }, revision.digest().toList())
        use(frame, unique.map { nodes[it] })
    }.getOrNull()
}
