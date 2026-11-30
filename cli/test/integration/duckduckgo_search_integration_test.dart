@Tags(['integration'])
library;

import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

void main() {
  group('DuckDuckGo search integration', () {
    test('returns live results for a simple query', () async {
      final provider = DuckDuckGoSearchProvider();

      final WebSearchResponse response;
      try {
        response = await provider.search('helge sverre', maxResults: 3);
      } on SearchApiException catch (error) {
        // The HTML endpoint answers HTTP 202 with a JavaScript anti-bot
        // challenge for datacenter and VPN addresses. That is a network
        // condition, not a parse regression — failing here made the suite
        // permanently red for everyone outside a residential IP, which is
        // how a real regression would go unnoticed. Any other status still
        // fails the test.
        if (error.message.contains('returned 202')) {
          markTestSkipped(
            'DuckDuckGo served its anti-bot challenge (HTTP 202); the HTML '
            'scrape cannot be exercised from this network.',
          );
          return;
        }
        rethrow;
      }

      expect(response.provider, 'duckduckgo');
      expect(response.query, 'helge sverre');
      expect(response.results, isNotEmpty);
      expect(
        response.results.any(
          (result) =>
              result.title.isNotEmpty &&
              result.url.toString().startsWith('http'),
        ),
        isTrue,
      );
    });
  });
}
