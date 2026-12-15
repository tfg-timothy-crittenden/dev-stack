package com.timcritt.tfg.system.security;

import com.timcritt.tfg.system.support.AuthenticationClient;
import com.timcritt.tfg.system.support.AuthenticationClient.Account;
import com.timcritt.tfg.system.support.TestConfig;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;

import java.util.EnumMap;
import java.util.Map;
import java.util.stream.Stream;

import static io.restassured.RestAssured.given;

class MaterialAdministrationIT {

    private static final String API =
            "/materials/api/toefl-speaking";

    private static final long NONEXISTENT_MATERIAL =
            Long.MAX_VALUE;

    private static final Map<Account, String> tokens =
            new EnumMap<>(Account.class);

    private record Operation(String method, String path) {}

    @BeforeAll
    static void authenticateAccounts() {
        for (Account account : Account.values()) {
            tokens.put(account, AuthenticationClient.login(account));
        }
    }

    static Stream<Arguments> forbiddenOperations() {
        return Stream.of(
                new Operation("HEAD",
                        API + "/sections-summaries"),

                new Operation("HEAD",
                        API + "/sections-summaries/drafts"),

                new Operation("GET",
                        API + "/material/5/section"),

                new Operation("HEAD",
                        API + "/material/5/section"),

                new Operation("POST",
                        API + "/material/section/upload"),

                new Operation("POST",
                        API + "/material/section/draft"),

                new Operation("PATCH",
                        API + "/material/"
                        + NONEXISTENT_MATERIAL + "/section"),

                new Operation("PATCH",
                        API + "/material/"
                        + NONEXISTENT_MATERIAL + "/publish"),

                new Operation("DELETE",
                        API + "/material/"
                        + NONEXISTENT_MATERIAL),

                new Operation("GET",
                        "/materials/api/nonexistent-security-test")

        ).flatMap(operation ->
                Stream.of(Account.STUDENT, Account.TEACHER)
                        .map(account -> Arguments.of(
                                account,
                                operation.method(),
                                operation.path()
                        ))
        );
    }

    @ParameterizedTest(name = "{0}: {1} {2}")
    @MethodSource("forbiddenOperations")
    void nonAdministratorCannotAccessRestrictedEndpoint(
            Account account,
            String method,
            String path
    ) {
        given()
                .spec(TestConfig.request())
                .auth().oauth2(tokens.get(account))
                .when()
                .request(method, path)
                .then()
                .statusCode(403);
    }
}
