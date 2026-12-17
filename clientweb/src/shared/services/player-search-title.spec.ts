import { searchTitle } from './player';

describe('searchTitle', () => {
  it('préfère le titre original en alphabet latin', () => {
    expect(searchTitle({ title: 'Meurtres au paradis', originalTitle: 'Death in Paradise' })).toBe('Death in Paradise');
    expect(searchTitle({ title: 'Amélie', originalTitle: "Le Fabuleux Destin d'Amélie Poulain" }))
      .toBe("Le Fabuleux Destin d'Amélie Poulain");
  });

  it('garde le titre traduit pour un original non latin ou absent', () => {
    expect(searchTitle({ title: 'Demon Slayer', originalTitle: '鬼滅の刃' })).toBe('Demon Slayer');
    expect(searchTitle({ title: 'Squid Game', originalTitle: '오징어 게임' })).toBe('Squid Game');
    expect(searchTitle({ title: 'Dune', originalTitle: null })).toBe('Dune');
    expect(searchTitle({ title: 'Dune', originalTitle: '  ' })).toBe('Dune');
  });
});
