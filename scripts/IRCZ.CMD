@ECHO OFF
REM IRCZ.CMD: IRCZ on a server asked for (the menu's IRC client)
SET -p server="IRC server (HOST[:PORT] [#CHANNEL ...]): "
IF DEFINED server IRCZ %server%
