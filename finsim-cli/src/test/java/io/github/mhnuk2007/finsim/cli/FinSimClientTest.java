package io.github.mhnuk2007.finsim.cli;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import org.junit.jupiter.api.Test;

class FinSimClientTest {

  @Test
  void encodePathSegmentPreservesOnlyUnreservedCharacters() {
    assertThat(FinSimClient.encodePathSegment("a-z_A.Z~ #?%[]/+;&=:"))
        .isEqualTo("a-z_A.Z~%20%23%3F%25%5B%5D%2F%2B%3B%26%3D%3A");
  }

  @Test
  void encodePathSegmentEncodesUtf8Bytes() {
    assertThat(FinSimClient.encodePathSegment("café-😀")).isEqualTo("caf%C3%A9-%F0%9F%98%80");
  }

  @Test
  void encodePathSegmentTreatsPercentEscapesAsLiteralInput() {
    assertThat(FinSimClient.encodePathSegment("%2F")).isEqualTo("%252F");
  }

  @Test
  void encodePathSegmentRejectsDotSegments() {
    for (String segment : new String[] {".", ".."}) {
      assertThatThrownBy(() -> FinSimClient.encodePathSegment(segment))
          .isInstanceOf(IllegalArgumentException.class)
          .hasMessage("Path segment must not be '.' or '..'.");
    }
  }

  @Test
  void encodePathSegmentPreservesDotsThatAreNotDotSegments() {
    assertThat(FinSimClient.encodePathSegment(".hidden")).isEqualTo(".hidden");
    assertThat(FinSimClient.encodePathSegment("a.b")).isEqualTo("a.b");
    assertThat(FinSimClient.encodePathSegment("...")).isEqualTo("...");
  }
}
