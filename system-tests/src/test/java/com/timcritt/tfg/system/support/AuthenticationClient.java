package com.timcritt.tfg.system.support;

import static io.restassured.RestAssured.given;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertFalse;

public final class AuthenticationClient {

    private static final String LOGIN_PATH = "/users/api/auth/login";

    private AuthenticationClient() {
    }

    public enum Account {
        STUDENT("jsmith"),
        TEACHER("mdoe"),
        ADMIN("rjohnson");

        private final String username;

        Account(String username) {
            this.username = username;
        }

        public String username() {
            return username;
        }
    }

    public static String login(Account account) {
        String password = System.getProperty(
                "test.demoPassword", "password");

        String token = given()
                .spec(TestConfig.request())
                .body("""
                        {
                            "username": "%s",
                            "password": "%s"
                        }
                        """.formatted(account.username(), password))
                .when()
                .post(LOGIN_PATH)
                .then()
                .statusCode(200)
                .extract()
                .path("token");

        assertNotNull(token, "Login must return a JWT");
        assertFalse(token.isBlank(), "JWT must not be empty");

        return token;
    }
}
