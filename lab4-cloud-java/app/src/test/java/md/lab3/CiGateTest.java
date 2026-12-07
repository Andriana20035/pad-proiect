package md.lab3;

import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

/**
 * Lab 4: demonstratia "CI rosu". Workflow-ul lab4-ci-cd.yml, pornit manual cu
 * fail_tests=true, seteaza LAB4_FORCE_FAIL=true: testul pica, deci imaginea Docker
 * nu se publica si deploy-ul nu ruleaza. In rularile normale testul trece.
 */
class CiGateTest {
    @Test void pipelineStopsWhenATestFails() {
        assertNotEquals("true", System.getenv("LAB4_FORCE_FAIL"),
                "Esec fortat (LAB4_FORCE_FAIL=true) pentru demonstratia CI rosu");
    }
}
