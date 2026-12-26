#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
check version ruby --version
same ruby 832040 ruby -e 'a,b=0,1;30.times{a,b=b,a+b};puts a'
same modules ok ruby -e 'require "openssl";require "yaml";require "json";require "zlib";require "socket";require "etc";puts "ok"'
same fiddle 5 ruby -W0 -e 'require "fiddle";puts Fiddle::Function.new(Fiddle::Handle::DEFAULT["strlen"],[Fiddle::TYPE_VOIDP],Fiddle::TYPE_LONG).call("abcde")'
check user ruby -e 'require "etc";puts Etc.getlogin || Etc.getpwuid.name'
export GEM_HOME=$work/gems PATH=$work/gems/bin:$PATH
check gem-version gem --version
if [ "${NET:-1}" = 1 ]; then
  same https 200 ruby -e 'require "net/http";puts Net::HTTP.get_response(URI("https://rubygems.org/api/v1/versions/rake/latest.json")).code'
  check gem-install gem install --no-document colored2
  printf 'source "https://rubygems.org"\ngem "rexml"\n' > Gemfile
  check bundle bundle install
  if command -v cc > /dev/null; then
    check gem-with-c gem install --no-document bigdecimal nkf || find "$GEM_HOME" -name mkmf.log -exec head -c 5000 {} \;
    same gem-c-runs 0.3e1 ruby -e 'gem "bigdecimal"; require "bigdecimal";puts BigDecimal("1")+2'
  fi
fi
finish
