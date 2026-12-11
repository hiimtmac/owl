package org.owl.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

// Asks the user to sign in to the tailnet. The one connection state that needs their action.
@Composable
internal fun SignInPrompt(url: String, onSignIn: (String) -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text("Sign in to the Owl tailnet as yourself. This is separate from the Tailscale app.")
        Button(onClick = { onSignIn(url) }) { Text("Sign in to Tailscale") }
    }
}
