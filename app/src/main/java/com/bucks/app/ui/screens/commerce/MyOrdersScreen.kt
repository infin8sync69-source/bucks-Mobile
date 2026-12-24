package com.bucks.app.ui.screens.commerce

import androidx.compose.ui.res.stringResource
import com.bucks.app.R
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.bucks.app.data.buyerTotal
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.screens.ago
import kotlinx.coroutines.delay

/** Every order I placed, newest first, with the shop's name, what I paid in all (shop and rider) and where it stands. */
@Composable
fun MyOrdersScreen(vm: BucksViewModel, onBack: () -> Unit, onOpen: (String) -> Unit) {
    com.bucks.app.ui.screens.ActivityHubScreen(
        vm = vm,
        initialFilter = com.bucks.app.ui.screens.ActivityFilter.ORDERS,
        embeddedInAccount = false,
        onBack = onBack,
        onOpen = { route ->
            if (route.startsWith("cloud-order/")) onOpen(route.removePrefix("cloud-order/"))
            else vm.open(route)
        }
    )
}
