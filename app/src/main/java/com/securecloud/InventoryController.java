package com.securecloud;

import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@Profile("inventory")
final class InventoryController {
    private static final String QUERY = """
            SELECT service_name, owner_team, criticality
            FROM inventory.service_catalog
            ORDER BY service_name LIMIT 100
            """;
    private final String url;
    private final String username;
    private final String password;

    InventoryController(
            @Value("${SECURECLOUD_DB_URL}") String url,
            @Value("${SECURECLOUD_DB_USER}") String username,
            @Value("${SECURECLOUD_DB_PASSWORD}") String password) {
        this.url = url;
        this.username = username;
        this.password = password;
    }

    @GetMapping("/api/v1/inventory")
    ResponseEntity<?> inventory() {
        List<ServiceSummary> items = new ArrayList<>();
        try (var connection = DriverManager.getConnection(url, username, password);
             var query = connection.prepareStatement(QUERY)) {
            query.setQueryTimeout(3);
            try (var rows = query.executeQuery()) {
                while (rows.next()) {
                    items.add(new ServiceSummary(rows.getString(1), rows.getString(2), rows.getString(3)));
                }
            }
            return ResponseEntity.ok(items);
        } catch (SQLException unavailable) {
            return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE)
                    .body(Map.of("error", "Inventory temporarily unavailable"));
        }
    }

    record ServiceSummary(String serviceName, String ownerTeam, String criticality) {}
}
