package com.loganscott.gigbook.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.LocationCity
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.dp
import com.loganscott.gigbook.data.Cities
import com.loganscott.gigbook.data.City
import com.loganscott.gigbook.data.friendly
import kotlinx.coroutines.delay

/** Search for a town or city; calls `picked` with just its name. Addresses are never asked for. */
@Composable
fun CityPicker(picked: (String) -> Unit) {
    val nav = LocalNav.current
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf(emptyList<City>()) }
    var searching by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    // Waits until typing pauses, so each search is one request (they cost money past Google's free allowance).
    LaunchedEffect(query) {
        if (query.trim().length < 2) { results = emptyList(); return@LaunchedEffect }
        delay(450)
        searching = true
        try { results = Cities.search(query); error = null } catch (e: Exception) { error = e.friendly }
        searching = false
    }
    Screen("Your city", navigation = { TextButton({ nav.pop() }) { Text("Cancel") } }) { pad ->
        Column(Modifier.padding(pad).fillMaxSize()) {
            OutlinedTextField(query, { query = it.take(100) }, Modifier.fillMaxWidth().padding(12.dp), placeholder = { Text("City, e.g. Nashville") },
                leadingIcon = { Icon(Icons.Default.Search, null) }, singleLine = true,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
                trailingIcon = { if (searching) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) })
            if (error != null) Footnote(error!!, MaterialTheme.colorScheme.error)
            if (query.isEmpty()) Empty("Find your city", Icons.Default.LocationCity, "Just the town or city: your address is never asked for or shared.")
            LazyColumn {
                items(results) { c ->
                    Column(Modifier.fillMaxWidth().clickable { picked(c.name); nav.pop() }.padding(horizontal = 16.dp, vertical = 10.dp)) {
                        Text(c.name)
                        if (c.region.isNotEmpty()) Footnote(c.region)
                    }
                }
            }
        }
    }
}

/** A row showing a city; tapping it opens the city search. */
@Composable
fun CityRow(label: String, city: String, picked: (String) -> Unit) {
    val nav = LocalNav.current
    LabeledRow(label, city.ifEmpty { "Choose" }) { nav.push { CityPicker(picked) } }
}
