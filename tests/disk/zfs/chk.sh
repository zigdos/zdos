#!/C:/APPS/ASH.APP
# chk.sh ZFS DATA: after a restart, what gen.sh and bulk.sh left
z=$1
ls $z/
ls $z/keepdir
cat $z/keepdir/renamed.txt
cat $z/keepdir/big2.txt
diff $2/big.txt $z/big.txt && echo BIGSAME
ls $z/bulk | wc -l
cat $z/bulk/file7.txt
echo "chk done"
