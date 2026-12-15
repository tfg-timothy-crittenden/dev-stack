package com.timcritt.tfg.system.security;

import com.timcritt.tfg.system.support.AuthenticationClient;
import com.timcritt.tfg.system.support.AuthenticationClient.Account;
import com.timcritt.tfg.system.support.TestConfig;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.EnumSource;

import static io.restassured.RestAssured.given;

@DisplayName("Authentication and authenticated access")
class AuthenticationIT {

    @ParameterizedTest
    @EnumSource(Account.class)
    @DisplayName("RF-01: Valid credentials allow authenticated access")
    void validCredentialsAllowAccess(Account account) {
        String token = AuthenticationClient.login(account);

        given()
                .spec(TestConfig.request())
                .auth().oauth2(token)
        .when()
                .get("/users/api/auth/me")
        .then()
                .statusCode(200);
    }

    @Test
    @DisplayName("RF-01: Invalid credentials are rejected")
    void invalidCredentialsAreRejected() {
        given()
                .spec(TestConfig.request())
                .body("""
                        {
                            "username": "jsmith",
                            "password": "incorrect-password"
                        }
                        """)
        .when()
                .post("/users/api/auth/login")
        .then()
                .statusCode(401);
    }

    @Test
    @DisplayName("RNF-02: Unauthenticated requests are rejected")
    void unauthenticatedRequestIsRejected() {
        given()
                .spec(TestConfig.request())
        .when()
                .get("/users/api/auth/me")
        .then()
                .statusCode(401);
    }

    @Test
    @DisplayName("RNF-02: Invalid JWT is rejected")
    void invalidTokenIsRejected() {
        given()
                .spec(TestConfig.request())
                .auth().oauth2("invalid-token")
        .when()
                .get("/users/api/auth/me")
        .then()
                .statusCode(401);
    }
}
