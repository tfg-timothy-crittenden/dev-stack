package com.timcritt.tfg.system.security;

import com.timcritt.tfg.system.support.AuthenticationClient;
import com.timcritt.tfg.system.support.AuthenticationClient.Account;
import com.timcritt.tfg.system.support.TestConfig;

import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;

import java.util.EnumMap;
import java.util.Map;
import java.util.stream.Stream;

import static io.restassured.RestAssured.given;

@DisplayName("Role-based access control")
class RoleAuthorizationIT {

    private static final Map<Account, String> tokens =
            new EnumMap<>(Account.class);

    @BeforeAll
    static void authenticateAccounts() {
        for (Account account : Account.values()) {
            tokens.put(account, AuthenticationClient.login(account));
        }
    }

    static Stream<Arguments> administrativeEndpoints() {
        return Stream.of(
                "/users/api/users/teachers",
                "/users/api/platform-invitations/pending-teachers",
                "/classrooms/api/classrooms",
                "/materials/api/toefl-speaking/sections-summaries",
                "/materials/api/toefl-speaking/sections-summaries/drafts"
        ).flatMap(endpoint ->
                Stream.of(Account.values()).map(account ->
                        Arguments.of(
                                endpoint,
                                account,
                                account == Account.ADMIN ? 200 : 403
                        )
                )
        );
    }

    @ParameterizedTest(name = "{1}: GET {0} -> {2}")
    @MethodSource("administrativeEndpoints")
    @DisplayName("RF-02, RNF-02: Administrative access restricted by role")
    void administrativeAccessRespectsRole(
            String endpoint,
            Account account,
            int expectedStatus
    ) {
        given()
                .spec(TestConfig.request())
                .auth().oauth2(tokens.get(account))
        .when()
                .get(endpoint)
        .then()
                .statusCode(expectedStatus);
    }
}
