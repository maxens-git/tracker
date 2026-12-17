import { toRatings } from './mdblist.service';

describe('toRatings', () => {
  it('keeps known sources with a value, in display order, formatted natively', () => {
    const ratings = toRatings({
      ids: { imdb: 'tt0137523', trakt: 432 },
      ratings: [
        { source: 'tmdb', value: 84, score: 84, votes: 33551, url: null },
        { source: 'tomatoes', value: 81, score: 81, votes: 250, url: '/m/fight_club' },
        { source: 'imdb', value: 8.8, score: 88, votes: 2690889, url: 207 },
        { source: 'metacriticuser', value: null, score: null, votes: null, url: null },
        { source: 'letterboxd', value: 4.3, score: 86, votes: 10, url: '/film/fight-club/' },
      ],
    }, 'movie');

    expect(ratings.map(r => [r.label, r.display])).toEqual([
      ['IMDb', '8.8'], ['Rotten Tomatoes', '81%'], ['Letterboxd', '4.3'],
    ]);
    expect(ratings[0].url).toBe('https://www.imdb.com/title/tt0137523/');
    expect(ratings[1].url).toBe('https://www.rottentomatoes.com/m/fight_club');
    expect(ratings.map(r => r.icon)).toEqual(['ratings/imdb.svg', 'ratings/rottentomatoes.svg', 'ratings/letterboxd.svg']);
    expect(ratings.map(r => r.votesDisplay)).toEqual(['2,7\u00a0M votes', '250 votes', '10 votes']);
  });

  it('omits the vote count when it is unknown', () => {
    const [r] = toRatings({ ratings: [{ source: 'rogerebert', value: 3, score: null, votes: null, url: 'x' }] }, 'movie');
    expect(r.votesDisplay).toBeNull();
  });

  it('returns nothing for an empty or missing payload', () => {
    expect(toRatings(null, 'tv')).toEqual([]);
    expect(toRatings({}, 'tv')).toEqual([]);
  });
});
