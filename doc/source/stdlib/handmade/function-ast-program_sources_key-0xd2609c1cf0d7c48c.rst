Returns the sum of the record keys of every module of this program's library that has a das file - compiled, served
from the module cache, or shared from an earlier compile - and 0 when one of them has no key. A module's key hashes
its cache record header and the policies it compiled under.
